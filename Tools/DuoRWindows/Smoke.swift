import Foundation
import Network
@main struct Smoke {
    static func main() throws {
        let key = Data(repeating: 7, count: 24)
        let listener = try NWListener(using: WindowLink.parameters(key))
        listener.newConnectionHandler = { c in
            c.start(queue: .main)
            WindowLink.receive(c, limit: 100) { data in
                guard data == Data("list".utf8) else { return }
                var payload = Data(repeating: 65, count: 512 * 1024)
                payload.append(10)
                c.send(content: payload, completion: .contentProcessed { _ in
                    c.receive(minimumIncompleteLength:1,maximumLength:1) { _,_,_,_ in c.cancel() }
                })
            }
        }
        listener.stateUpdateHandler = { state in
            guard case .ready = state, let port = listener.port else { return }
            let c = NWConnection(host:"127.0.0.1",port:port,using: WindowLink.parameters(key))
            c.stateUpdateHandler = { print($0) }
            c.start(queue: .main)
            c.send(content:Data("list\n".utf8),completion:.idempotent)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {
            WindowLink.receive(c,limit:600000) { data in
                print(data == Data(repeating:65,count:512 * 1024) ? "OK" : "FAIL")
                exit(data == Data(repeating:65,count:512 * 1024) ? 0 : 1)
            }
        }
        }
        listener.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+5) { exit(2) }
        dispatchMain()
    }
}
