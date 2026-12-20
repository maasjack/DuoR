import SwiftUI
import Network
import ApplicationServices
import CryptoKit

@MainActor final class Host: ObservableObject {
    @Published var status = "正在启动…"
    @Published var code = ""
    @Published var trusted = AXIsProcessTrusted()
    // A minimized helper still handles interactive network requests.
    private let activity = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiatedAllowingIdleSystemSleep, .automaticTerminationDisabled],
        reason: "Serve paired DuoR window switch requests")
    private var activation: Task<Void, Never>?
    private var listener: NWListener?
    private var elements: [UUID: AXUIElement] = [:]
    private var icons: [pid_t: Data] = [:]

    private let input = InputHost()
    @Published var allowInput = false {
        didSet { if !allowInput { input.stop() } }
    }
    @Published var inputActive = false
    init() {
        input.changed = { [weak self] active in self?.inputActive = active }
        start()
    }
    func stopInput() { input.stop() }
    func start(reset: Bool = false) {
        activation?.cancel()
        input.stop()
        listener?.cancel()
        do {
            let dir = URL.applicationSupportDirectory.appending(path:"DuoRWindows")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let file = dir.appending(path:"pairing")
            var key = try? Data(contentsOf:file)
            if reset || key?.count != 24 {
                key = SymmetricKey(size:.bits192).withUnsafeBytes { Data($0) }
                try key!.write(to:file,options:.atomic)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            }
            code = key!.base64EncodedString()
            let server = try NWListener(using:WindowLink.parameters(key!),on:WindowLink.port)
            listener = server
            server.stateUpdateHandler = { [weak self, weak server] state in
                Task { @MainActor in
                    guard let self, server === self.listener else { return }
                    switch state {
                    case .ready: self.status = "等待 DuoR 连接"
                    case .failed(let e): self.status = e.localizedDescription
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] c in
                c.start(queue:.main)
                DispatchQueue.main.asyncAfter(deadline:.now()+6) { [weak self] in
                    if self?.input.owns(c) != true { c.cancel() }
                }
                WindowLink.receive(c,limit:64) { [weak self, weak server] bytes in
                    guard let bytes, let cmd = String(data:bytes,encoding:.utf8) else { c.cancel(); return }
                    Task { @MainActor [weak self, weak server] in
                        guard let self, server === self.listener else { c.cancel(); return }
                        self.handle(cmd,c)
                    }
                }
            }
            server.start(queue:.main)
        } catch { status = error.localizedDescription }
    }

    private func attr<T>(_ e:AXUIElement,_ name:String) -> T? {
        var v:CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,name as CFString,&v) == .success else { return nil }
        return v as? T
    }

    private func snapshot() -> [WindowItem] {
        var result:[WindowItem] = []
        var next:[UUID:AXUIElement] = [:]
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() {
            let pid = app.processIdentifier
            let ax = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(ax,0.12)
            guard let windows:[AXUIElement] = attr(ax,kAXWindowsAttribute) else { continue }
            let focus:AXUIElement? = pid == front ? attr(ax,kAXFocusedWindowAttribute) : nil
            let name = app.localizedName ?? "应用"
            if icons[pid] == nil, let icon = app.icon {
                let img = NSImage(size:NSSize(width:32,height:32))
                img.lockFocus()
                icon.draw(in:NSRect(x:0,y:0,width:32,height:32))
                img.unlockFocus()
                if let data = img.tiffRepresentation {
                    icons[pid] = NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:])
                }
            }
            for (idx,w) in windows.enumerated() {
                let role:String = attr(w,kAXSubroleAttribute) ?? ""
                guard role == kAXStandardWindowSubrole || role == kAXDialogSubrole else { continue }
                let id = elements.first(where:{ CFEqual($0.value,w) })?.key ?? UUID()
                next[id] = w
                let title:String = attr(w,kAXTitleAttribute) ?? ""
                result.append(WindowItem(id:id,app:name,title:title.isEmpty ? "\(name) · \(idx+1)" : String(title.prefix(150)),active:focus.map{ CFEqual($0,w) } ?? false,icon:icons[pid]))
            }
        }
        elements = next
        return result
    }
    private func handle(_ cmd:String,_ c:NWConnection) {
        trusted = AXIsProcessTrusted()
        if cmd == "input-v1" {
            if trusted && allowInput {
                input.start(c)
            } else {
                let reason = trusted ? "disabled" : "permission"
                c.send(content:Data((reason+"\n").utf8),completion:.idempotent)
            }
            return
        }
        var message:String?
        if !trusted { message = "请在 Mac 的辅助功能中允许 DuoR Windows" }
        else if cmd != "list" {
            guard let id = UUID(uuidString:cmd),let w = elements[id] else {
                reply(c,"窗口已关闭"); return
            }
            var pid:pid_t = 0
            if AXUIElementGetPid(w,&pid) == .success,let app = NSRunningApplication(processIdentifier:pid) {
                activation?.cancel()
                let target = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(target, 0.4)
                AXUIElementSetMessagingTimeout(w, 0.4)
                app.unhide()
                AXUIElementSetAttributeValue(w,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
                // NSRunningApplication.activate alone can be declined when
                // the sender isn't the active application. Use AX to request
                // foreground focus, then raise the exact window after restore.
                activation = Task { @MainActor [weak self] in
                    guard let self else { c.cancel(); return }
                    for delay in [0, 120, 300] {
                        if delay > 0 {
                            do { try await Task.sleep(for:.milliseconds(delay)) }
                            catch { c.cancel(); return }
                        }
                        guard !Task.isCancelled, !app.isTerminated else { c.cancel(); return }
                        let focused: AXUIElement? = self.attr(target,kAXFocusedWindowAttribute)
                        if app.isActive, let focused, CFEqual(focused,w) {
                            self.reply(c,nil)
                            return
                        }
                        if !app.isActive {
                            AXUIElementSetAttributeValue(target,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
                        }
                        AXUIElementSetAttributeValue(w,kAXMainAttribute as CFString,kCFBooleanTrue)
                        AXUIElementPerformAction(w,kAXRaiseAction as CFString)
                        AXUIElementSetAttributeValue(w,kAXFocusedAttribute as CFString,kCFBooleanTrue)
                    }
                    self.reply(c,app.isActive ? nil : "请检查辅助功能权限")
                }
                return
            } else { message = "窗口已关闭" }
        }
        reply(c,message)
    }
    private func reply(_ c:NWConnection,_ message:String?) {
        let items = trusted ? snapshot() : []
        let text = message ?? "已连接 · \(items.count) 个窗口"
        if status != text { status = text }
        guard var bytes = try? JSONEncoder().encode(WindowReply(windows:items,message:message)) else { c.cancel(); return }
        bytes.append(10)
        // contentProcessed only means that Network.framework accepted the
        // bytes. Cancelling here truncates multi-packet replies over Wi-Fi.
        // The phone closes after reading the newline. Keep the existing
        // six-second deadline as a bound for unresponsive peers.
        c.send(content:bytes,completion:.contentProcessed { error in
            guard error == nil else { c.cancel(); return }
            c.receive(minimumIncompleteLength: 1, maximumLength: 1) { _,_,_,_ in
                c.cancel()
            }
        })
    }
}

@main struct Helper: App {
    @StateObject private var host = Host()
    var body: some Scene {
        Window("DuoR Windows",id:"windows") {
            VStack(alignment:.leading,spacing:16) {
                Label("DuoR 窗口切换",systemImage:"macwindow.on.rectangle").font(.title.bold())
                Text(host.status).foregroundStyle(.secondary)
                Text("1. 允许辅助功能，以便读取窗口标题和切换窗口。")
                Button(host.trusted ? "辅助功能已授权" : "打开辅助功能设置") {
                    NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }.disabled(host.trusted)
                Text("2. 在 DuoR 的窗口栏点「配对 Mac」，粘贴配对码。")
                HStack {
                    Button("复制配对码") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(host.code,forType:.string)
                    }
                    Button("重置配对码") { host.start(reset:true) }
                }
                Toggle("允许仅键鼠控制", isOn:$host.allowInput).toggleStyle(.switch)
                Text(host.inputActive ? "● 键鼠已连接，关闭开关可立即断开" : "开启后，持有配对码的设备可直接操作本机键盘和鼠标。退出助手后恢复关闭。")
                    .font(.callout).foregroundStyle(host.inputActive ? Color.green : Color.secondary)
                DisclosureGroup("显示配对码") { Text(host.code).font(.body.monospaced()).textSelection(.enabled) }
                Text("仅在可信网络使用。持有码的设备可以查看窗口标题并切换窗口。最小化后继续运行，退出后停止服务。").font(.callout).foregroundStyle(.secondary)
            }.padding(26).frame(width:430)
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in host.stopInput() }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in host.trusted = AXIsProcessTrusted() }
        }.windowResizability(.contentSize)
    }
}
