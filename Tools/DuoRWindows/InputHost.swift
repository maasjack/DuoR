import AppKit
import Network

@MainActor final class InputHost {
    private var peer: NWConnection?
    private var deadline: Task<Void,Never>?
    private var buffer = Data()
    private var held = Set<UInt16>()
    private var lastClick: (time: TimeInterval, point: CGPoint, secondary: Bool)?
    private var clickCount: Int64 = 1
    private var left = false, right = false, caps = false
    private let source = CGEventSource(stateID:.privateState)
    var changed: ((Bool) -> Void)?
    private var flags: CGEventFlags {
        var f: CGEventFlags = []
        for k in held {
            switch k {
            case 54,55: f.insert(.maskCommand)
            case 56,60: f.insert(.maskShift)
            case 58,61: f.insert(.maskAlternate)
            case 59,62: f.insert(.maskControl)
            default: break
            }
        }
        if caps { f.insert(.maskAlphaShift) }
        return f
    }
    func start(_ c: NWConnection) {
        stop()
        peer = c
        changed?(true)
        c.send(content: Data("ready\n".utf8), completion:.idempotent)
        arm()
        read(c)
    }
    func owns(_ c:NWConnection) -> Bool { peer === c }
    private func arm() {
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(7)) } catch { return }
            self?.stop()
        }
    }
    func stop() {
        guard let c = peer else { return }
        peer = nil
        deadline?.cancel()
        buffer.removeAll()
        if left { post(.button(right:false,down:false)) }
        if right { post(.button(right:true,down:false)) }
        lastClick = nil
        caps = false
        for k in Array(held) { post(.key(k,false)) }
        c.cancel()
        changed?(false)
    }
    private func read(_ c:NWConnection) {
        c.receive(minimumIncompleteLength:1,maximumLength:16384) { [weak self] data,_,end,error in
            Task { @MainActor in
                guard let self, self.peer === c else { return }
                guard AXIsProcessTrusted(), let data, error == nil else { self.stop(); return }
                self.buffer.append(data)
                while let i = self.buffer.firstIndex(of:10) {
                    let line = self.buffer[..<i]
                    guard line.count < 256, let event = try? JSONDecoder().decode(DeskInput.self,from:line)
                    else { self.stop(); return }
                    self.buffer.removeSubrange(...i)
                    self.post(event)
                }
                if end || self.buffer.count > 256 { self.stop(); return }
                self.read(c)
            }
        }
    }
    private func post(_ input:DeskInput) {
        switch input {
        case .ping: arm()
        case .caps(let on): caps = on
        case .key(let k,let down):
            guard k < 128 else { return }
            let repeated = down && held.contains(k)
            if down { held.insert(k) } else { held.remove(k) }
            let e = CGEvent(keyboardEventSource:source, virtualKey:k, keyDown:down)
            if repeated { e?.setIntegerValueField(.keyboardEventAutorepeat,value:1) }
            send(e)
        case .scroll(let x,let y):
            let e = CGEvent(scrollWheelEvent2Source:source,units:.pixel,wheelCount:2,
                wheel1:Int32(max(-1200,min(1200,y.rounded()))),wheel2:Int32(max(-1200,min(1200,x.rounded()))),wheel3:0)
            send(e)
        case .move(let dx,let dy):
            guard var p = CGEvent(source:nil)?.location else { return }
            p.x += max(-1200,min(1200,dx))
            p.y += max(-1200,min(1200,dy))
            let e = CGEvent(mouseEventSource:source, mouseType:left ? .leftMouseDragged : right ? .rightMouseDragged : .mouseMoved,
                mouseCursorPosition:p,mouseButton:right ? .right:.left)
            e?.setDoubleValueField(.mouseEventDeltaX,value:dx)
            e?.setDoubleValueField(.mouseEventDeltaY,value:dy)
            send(e)
        case .button(let secondary,let down):
            guard let p = CGEvent(source:nil)?.location else { return }
            if down {
                let now = ProcessInfo.processInfo.systemUptime
                if let lastClick, lastClick.secondary == secondary,
                   now - lastClick.time <= NSEvent.doubleClickInterval,
                   hypot(p.x-lastClick.point.x,p.y-lastClick.point.y) < 5 {
                    clickCount += 1
                } else { clickCount = 1 }
                lastClick = (now,p,secondary)
            }
            if secondary { right = down } else { left = down }
            let type: CGEventType = secondary ? (down ? .rightMouseDown:.rightMouseUp) : (down ? .leftMouseDown:.leftMouseUp)
            let e = CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:p,mouseButton:secondary ? .right:.left)
            e?.setIntegerValueField(.mouseEventClickState,value:clickCount)
            send(e)
        }
    }
    private func send(_ event: CGEvent?) {
        event?.flags = flags
        event?.post(tap:.cghidEventTap)
    }
}
