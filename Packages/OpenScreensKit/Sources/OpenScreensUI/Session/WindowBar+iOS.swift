#if os(iOS)
import SwiftUI
import Network
import Security

@MainActor @Observable final class WindowClient {
    var items:[WindowItem] = []
    var message = "配对 Mac"
    var paired = false
    private var needsSave = false
    private var authenticated = false
    private var failures = 0
    private var host = ""
    private var key:Data?
    private var connection:NWConnection?
    private var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"DuoR.Windows",kSecAttrAccount as String:host]
    }
    func configure(host:String) {
        stop()
        self.host = host
        var request = query
        request[kSecReturnData as String] = true
        var data:CFTypeRef?
        SecItemCopyMatching(request as CFDictionary,&data)
        key = data as? Data
        paired = key != nil
        message = paired ? "正在连接…" : "配对 Mac"
        refresh()
    }
    func stop() {
        connection?.cancel()
        connection = nil
        items = []
        needsSave = false
        key = nil
        paired = false
    }
    func forget() {
        SecItemDelete(query as CFDictionary)
        stop()
        message = "配对 Mac"
    }
    func pair(_ data:Data) {
        // Preserve the saved key until the replacement is verified.
        stop()
        key = data
        needsSave = true
        paired = true
        message = "正在验证…"
        refresh()
    }
    func refresh(_ id:UUID? = nil) {
        guard let key,connection == nil || id != nil else { return }
        connection?.cancel()
        let c = NWConnection(host:NWEndpoint.Host(host),port:WindowLink.port,using:WindowLink.parameters(key))
        connection = c
        authenticated = false
        c.stateUpdateHandler = { [weak self, weak c] state in
            Task { @MainActor in
                guard let self, let c, self.connection === c else { return }
                switch state {
                case .ready: self.authenticated = true
                case .failed(.tls) where !self.authenticated:
                    self.connection = nil
                    self.items = []
                    self.message = "加密验证失败 · 请核对配对码"
                    c.cancel()
                default: break
                }
            }
        }
        c.start(queue:.main)
        c.send(content:Data(((id?.uuidString ?? "list")+"\n").utf8),completion:.idempotent)
        DispatchQueue.main.asyncAfter(deadline:.now()+5) { c.cancel() }
        WindowLink.receive(c,limit:8_388_608) { [weak self] data in
            c.cancel()
            let response = data.flatMap { try? JSONDecoder().decode(WindowReply.self,from:$0) }
            Task { @MainActor in
                guard let self, self.connection === c else { return }
                self.connection = nil
                guard let response else {
                    self.failures += 1
                    if self.failures >= 3 { self.items = [] }
                    self.message = self.authenticated
                        ? "窗口列表传输中断 · 正在重试"
                        : "无法连接助手 · 请检查网络和地址"
                    return
                }
                self.failures = 0
                if self.needsSave {
                    var save = self.query
                    save[kSecValueData as String] = key
                    save[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                    let result = SecItemAdd(save as CFDictionary,nil)
                    if result == errSecDuplicateItem {
                        let change = [kSecValueData as String:key]
                        self.needsSave = SecItemUpdate(self.query as CFDictionary,change as CFDictionary) != errSecSuccess
                    } else {
                        self.needsSave = result != errSecSuccess
                    }
                }
                let order = self.items.map(\.id)
                let updated = response.windows.sorted {
                    (order.firstIndex(of:$0.id) ?? Int.max) < (order.firstIndex(of:$1.id) ?? Int.max)
                }
                if self.items != updated { self.items = updated }
                self.message = response.message ?? "没有可切换的窗口"
            }
        }
    }
}

struct WindowBar: View {
    let session:RemoteSession
    @Binding var grid:Bool
    @State private var client = WindowClient()
    @State private var pairing = false
    @State private var code = ""
    @Environment(\.scenePhase) private var phase
    private var enabled:Bool { session.canSendInput && phase == .active }
    private var secret:Data? { Data(base64Encoded:code.trimmingCharacters(in:.whitespacesAndNewlines)) }
    var body: some View {
        HStack(spacing:4) {
            if !enabled {
                Text("窗口切换不可用").font(.caption).padding(.leading)
                Spacer()
            } else if client.items.isEmpty {
                Button { pairing = true } label: {
                    Label(client.message,systemImage:"macwindow.on.rectangle").lineLimit(1)
                }.padding(.leading,10)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:5) {
                            ForEach(client.items) { item in tile(item,large:false).id(item.id) }
                        }
                    }
                    .onChange(of:client.items.first(where:{$0.active})?.id,initial:true) { _,id in
                        if let id { withAnimation { proxy.scrollTo(id,anchor:.center) } }
                    }
                }
                Button { grid.toggle() } label: {
                    Image(systemName:grid ? "xmark" : "square.grid.2x2").frame(width:44,height:44)
                }.accessibilityLabel(grid ? "关闭窗口列表" : "全部窗口")
            }
        }
        .font(.subheadline).foregroundStyle(.white).buttonStyle(.plain)
        .padding(.leading,4).frame(height:44).background(.black.opacity(0.78),in:RoundedRectangle(cornerRadius:12))
        .padding(.horizontal,10)
        .task(id:enabled ? session.computer.host : "") {
            guard enabled else { client.stop(); grid = false; return }
            client.configure(host:session.computer.host)
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(1.6)) } catch { return }
                client.refresh()
            }
        }
        .onDisappear { client.stop() }
        .onChange(of:client.items.isEmpty) { _,empty in if empty { grid = false } }
        .sheet(isPresented:$pairing,onDismiss:{code = ""}) {
            NavigationStack {
                Form {
                    Section("远程 Mac · "+session.computer.host) {
                        Text("打开 Mac 上的 DuoR Windows，允许辅助功能并复制配对码。")
                        SecureField("粘贴配对码",text:$code).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("配对") {
                            if let secret, enabled { client.pair(secret); pairing = false }
                        }.disabled(secret?.count != 24 || !enabled)
                        if client.paired { Button("取消配对",role:.destructive) { client.forget(); pairing = false } }
                    }
                }.navigationTitle("窗口切换栏").toolbar { Button("关闭") { pairing = false } }
            }
        }
        .overlay(alignment:.top) {
            if grid {
                // The parent supplies the available lower-screen height.
                overview
            }
        }
    }
    let overviewHeight:CGFloat
    private var overview:some View {
        VStack(spacing:4) {
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:138),spacing:8)],spacing:8) {
                    ForEach(client.items) { item in tile(item,large:true) }
                }
            }
            Button("配对设置") { pairing = true }.font(.caption)
        }.padding(10).frame(height:overviewHeight).background(Color(white:0.1),in:RoundedRectangle(cornerRadius:14))
        .padding(.horizontal,10).offset(y:48)
    }
    private func tile(_ item:WindowItem,large:Bool) -> some View {
        Button {
            guard enabled else { return }
            grid = false
            client.refresh(item.id)
        } label: {
            HStack(spacing:6) {
                if let bytes = item.icon, let image = UIImage(data:bytes) {
                    Image(uiImage:image).resizable().frame(width:large ? 30:24,height:large ? 30:24)
                } else { Image(systemName:"macwindow") }
                VStack(alignment:.leading) {
                    Text(item.title).font(.system(size:13,weight:.medium)).lineLimit(large ? 2:1)
                    if large { Text(item.app).font(.caption2).foregroundStyle(.secondary) }
                }
            }.padding(.horizontal,9).frame(maxWidth:large ? .infinity:158,minHeight:large ? 62:36)
            .background(item.active ? Color.blue:Color(white:0.21),in:RoundedRectangle(cornerRadius:9))
        }.buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel(item.app+" "+item.title)
    }
}
#endif
