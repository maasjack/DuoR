#if os(iOS)
import SwiftUI
import Network
import Security
import OpenScreensCore

@MainActor @Observable final class DeskClient: DeckKeyboardTarget {
    var latchedModifiers: KeyModifiers = []
    var modifiersAreLocked = false
    let hapticsEnabled = true
    let keyboardKind = ComputerKind.mac
    var ready = false
    var busy = false
    var hint = "请在 Mac 的 DuoR Windows 中开启「允许仅键鼠控制」"
    @ObservationIgnored private var peer: NWConnection?
    @ObservationIgnored private var heartbeat: Task<Void,Never>?
    func hardwareModifier(_ key:ModifierKey, down:Bool) { send(.key(key.macKeyCode,down)) }
    func hardwareKeyDown(_ stroke:KeyStroke) {
        if let k = stroke.macKeyCode { send(.key(k,true)) }
    }
    func hardwareKeyUp(key:Int) {
        if let k = KeyCodes.macKeyCode(forHIDUsage:key) { send(.key(k,false)) }
    }
    func hardwareCapsLock(isOn:Bool) { send(.caps(isOn)) }
    func toggleLatched(_ modifier:KeyModifiers) {
        latchedModifiers.formSymmetricDifference(modifier)
        if latchedModifiers.isEmpty { modifiersAreLocked = false }
    }
    func send(_ input:DeskInput) {
        guard ready, let peer, var data = try? JSONEncoder().encode(input) else { return }
        data.append(10)
        peer.send(content:data,completion:.idempotent)
    }
    func stop(_ reason:String = "已断开") {
        heartbeat?.cancel()
        peer?.cancel()
        peer = nil
        latchedModifiers = []
        modifiersAreLocked = false
        busy = false
        ready = false
        hint = reason
    }
    private func keyQuery(_ host:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:"DuoR.Windows",
         kSecAttrAccount as String:host]
    }
    func connect(host:String,code:String) {
        stop("正在连接…")
        let query = keyQuery(host)
        var lookup = query
        lookup[kSecReturnData as String] = true
        var stored:CFTypeRef?
        SecItemCopyMatching(lookup as CFDictionary,&stored)
        let candidate = code.isEmpty ? stored as? Data : Data(base64Encoded:code)
        guard let key = candidate, key.count == 24 else { hint = "请粘贴 Mac 助手中的配对码"; return }
        let c = NWConnection(host:NWEndpoint.Host(host),port:WindowLink.port,using:WindowLink.parameters(key))
        peer = c
        busy = true
        c.start(queue:DispatchQueue.global(qos:.userInitiated))
        c.send(content:Data("input-v1\n".utf8),completion:.idempotent)
        DispatchQueue.main.asyncAfter(deadline:.now()+6) { [weak self] in
            if let self,self.peer === c,!self.ready { self.stop("连接超时，请检查地址和 Mac 助手版本") }
        }
        WindowLink.receive(c,limit:128) { [weak self] bytes in
            Task { @MainActor in
                guard let self,self.peer === c else { return }
                switch bytes.flatMap({String(data:$0,encoding:.utf8)}) {
                case "disabled": self.stop("请在 Mac 助手中打开「允许仅键鼠控制」"); return
                case "permission": self.stop("请在 Mac 辅助功能中允许 DuoR Windows"); return
                case "ready": break
                default: self.stop("无法连接，请检查 Mac 助手、地址和配对码"); return
                }
                if !code.isEmpty {
                    let query = self.keyQuery(host)
                    var save = query
                    save[kSecValueData as String] = key
                    save[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                    if SecItemAdd(save as CFDictionary,nil) == errSecDuplicateItem {
                        SecItemUpdate(query as CFDictionary,[kSecValueData as String:key] as CFDictionary)
                    }
                }
                self.busy = false
                self.ready = true
                self.heartbeat = Task { [weak self] in
                    while !Task.isCancelled {
                        self?.send(.ping)
                        do { try await Task.sleep(for:.seconds(2)) } catch { return }
                    }
                }
                c.receive(minimumIncompleteLength:1,maximumLength:1) { [weak self] _,_,_,_ in
                    Task { @MainActor in
                        if let self,self.peer === c { self.stop("连接已结束，请重新连接") }
                    }
                }
            }
        }
    }
}

struct InputOnlyView: View {
    let computers:[Computer]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var client = DeskClient()
    @State private var host = ""
    @State private var code = ""
    var body: some View {
        Group {
            if client.ready {
                DeskSurface(client:client,host:host) { client.stop(); dismiss() }
            } else {
                NavigationStack {
                    Form {
                        Section {
                            Label(client.hint,systemImage:"keyboard")
                        } footer: { Text("使用电脑自己的显示器。手机只发送键鼠操作，不连接远程桌面。") }
                        if !computers.isEmpty {
                            Section("已保存的 Mac") {
                                ForEach(computers) { mac in
                                    Button {
                                        host = mac.host
                                        code = ""
                                        client.connect(host:host,code:"")
                                    } label: {
                                        HStack {
                                            Label(mac.displayName,systemImage:"desktopcomputer")
                                            Spacer()
                                            Image(systemName:"chevron.right")
                                        }
                                    }.disabled(client.busy)
                                }
                            }
                        }
                        Section("直接连接") {
                            TextField("Mac 的 IP 或主机名",text:$host).disabled(client.busy)
                            SecureField("已配对可留空",text:$code).disabled(client.busy)
                            Button("连接键鼠") {
                                host = host.trimmingCharacters(in:.whitespacesAndNewlines)
                                client.connect(host:host,code:code.trimmingCharacters(in:.whitespacesAndNewlines))
                            }.disabled(client.busy || host.trimmingCharacters(in:.whitespaces).isEmpty)
                        }.textInputAutocapitalization(.never).autocorrectionDisabled()
                    }.navigationTitle("仅键鼠").toolbar { Button("关闭") { dismiss() } }
                }
            }
        }
        .onChange(of:phase) { _,value in
            if value != .active && (client.ready || client.busy) { client.stop("已暂停，请重新连接") }
        }
        .onDisappear { client.stop() }
    }
}

private struct DeskSurface:View {
    let client:DeskClient
    let host:String
    let close:()->Void
    @State private var keyboard:LaptopKeyboardInput
    init(client:DeskClient,host:String,close:@escaping ()->Void) {
        self.client = client
        self.host = host
        self.close = close
        _keyboard = State(initialValue:LaptopKeyboardInput(session:client))
    }
    var body:some View {
        GeometryReader { g in
            let upper = (g.size.height + g.safeAreaInsets.bottom - g.safeAreaInsets.top) / 2
            VStack(spacing:0) {
                VStack(spacing:4) {
                    HStack {
                        Circle().fill(.green).frame(width:8,height:8)
                        Text(host).lineLimit(1)
                        Spacer()
                        Button("断开",action:close).buttonStyle(.bordered)
                    }.font(.subheadline)
                    LaptopKeyboard(session:client,input:keyboard)
                        .frame(maxHeight:min(g.size.width/2.5,max(80,upper-54)))
                }.padding(.horizontal,10).padding(.bottom,6).frame(height:upper)
                Divider()
                ZStack {
                    RoundedRectangle(cornerRadius:22).fill(Color(white:0.20))
                    VStack(spacing:10) {
                        Image(systemName:"hand.draw").font(.largeTitle)
                        Text("轻点左键 · 双指轻点右键 · 双指滚动")
                        Text("长按拖动").font(.caption)
                    }.font(.subheadline).foregroundStyle(.white.opacity(0.48)).allowsHitTesting(false)
                    DeskPad(client:client)
                }.clipShape(RoundedRectangle(cornerRadius:22)).padding(10)
            }
        }.background(Color(white:0.11).ignoresSafeArea()).environment(\.colorScheme,.dark)
        .onDisappear { keyboard.releaseAll() }
        .statusBarHidden().persistentSystemOverlays(.hidden)
    }
}

private struct DeskPad:UIViewRepresentable {
    let client:DeskClient
    func makeCoordinator()->Gestures { Gestures(client) }
    func makeUIView(context:Context)->UIView {
        let v = UIView()
        v.isMultipleTouchEnabled = true
        let handler = context.coordinator
        let pan = UIPanGestureRecognizer(target:handler,action:#selector(Gestures.pan(_:)))
        pan.maximumNumberOfTouches = 2
        let drag = UILongPressGestureRecognizer(target:handler,action:#selector(Gestures.drag(_:)))
        drag.minimumPressDuration = 0.32
        let one = UITapGestureRecognizer(target:handler,action:#selector(Gestures.tap(_:)))
        let two = UITapGestureRecognizer(target:handler,action:#selector(Gestures.tap(_:)))
        two.numberOfTouchesRequired = 2
        one.require(toFail:two)
        for r in [pan,drag,one,two] { v.addGestureRecognizer(r) }
        return v
    }
    func updateUIView(_ view:UIView,context:Context) {}
    @MainActor final class Gestures:NSObject {
        let client:DeskClient
        init(_ client:DeskClient) { self.client = client }
        var last = CGPoint.zero
        @objc func tap(_ r:UITapGestureRecognizer) {
            let right = r.numberOfTouchesRequired == 2
            client.send(.button(right:right,down:true))
            client.send(.button(right:right,down:false))
        }
        @objc func pan(_ r:UIPanGestureRecognizer) {
            guard r.state == .changed || r.state == .began else { return }
            let d = r.translation(in:r.view)
            r.setTranslation(.zero,in:r.view)
            client.send(r.numberOfTouches == 2 ? .scroll(d.x*2,d.y*2) : .move(d.x*2,d.y*2))
        }
        @objc func drag(_ r:UILongPressGestureRecognizer) {
            let p = r.location(in:r.view)
            switch r.state {
            case .began: client.send(.button(right:false,down:true))
            case .changed: client.send(.move((p.x-last.x)*2,(p.y-last.y)*2))
            default: client.send(.button(right:false,down:false))
            }
            last = p
        }
    }
}
#endif
