// WebRTC 控制：允许 / 跟随出口 IP / 禁用，以及「网页通过 WebRTC 能看到哪个 IP」的检测
import Foundation
import Network

enum WebRTCMode: String, CaseIterable {
    case allow, bind, block

    var title: String {
        switch self {
        case .allow: return "允许"
        case .bind: return "跟随出口 IP"
        case .block: return "禁用"
        }
    }

    var shortTitle: String {
        switch self {
        case .allow: return "允许"
        case .bind: return "跟随出口"
        case .block: return "已禁用"
        }
    }

    var explanation: String {
        switch self {
        case .allow: return "不做限制，开着系统代理时网页可能看到真实 IP"
        case .bind: return "拦截绕过代理的 WebRTC 请求，网页只能看到出口 IP"
        case .block: return "拦截所有 WebRTC 请求，网页拿不到任何公网 IP"
        }
    }

    var symbol: String {
        switch self {
        case .allow: return "video"
        case .bind: return "link"
        case .block: return "video.slash"
        }
    }
}

/// 网页通过 WebRTC 能拿到的公网 IP 和出口 IP 的比较结果
enum WebRTCCheck: Equatable {
    case checking
    case matches(String)   // 和出口 IP 一致
    case leaks(String)     // 和出口 IP 不一致：网页能看到另一个 IP（通常是真实 IP）
    case hidden            // 拿不到公网 IP（已被拦截）

    var isLeak: Bool { if case .leaks = self { return true } else { return false } }
}

enum WebRTC {
    /// 用户选择的模式；规则在重启后会失效，NetBar 启动时会按这里重新应用
    static var mode: WebRTCMode {
        get { WebRTCMode(rawValue: UserDefaults.standard.string(forKey: "webrtc.mode") ?? "") ?? .allow }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "webrtc.mode") }
    }

    /// 防火墙里实际生效的模式；组件未安装或版本太旧时返回 nil
    static func status() -> WebRTCMode? {
        KillSwitch.runHelper("webrtc-status").flatMap(WebRTCMode.init(rawValue:))
    }

    static func apply(_ m: WebRTCMode) -> Bool {
        KillSwitch.runHelper("webrtc-\(m.rawValue)") == m.rawValue
    }

    /// 用和浏览器相同的方式（STUN）取公网 IP，再和出口 IP 比较
    static func check(exitIP: String) async -> WebRTCCheck {
        guard let ip = await StunProbe.publicIP() else { return .hidden }
        // 出口是 IPv6 时没法和 STUN 拿到的 IPv4 比较，不当作泄露
        return ip == exitIP || exitIP.contains(":") ? .matches(ip) : .leaks(ip)
    }
}

/// STUN 绑定请求：和浏览器里 WebRTC 获取公网 IP 的方式相同
enum StunProbe {
    static let servers: [(String, UInt16)] = [
        ("stun.l.google.com", 19302), ("stun.cloudflare.com", 3478), ("global.stun.twilio.com", 3478),
    ]

    /// 返回 STUN 服务器看到的公网 IPv4；全部超时返回 nil
    static func publicIP(timeout: TimeInterval = 2.5) async -> String? {
        await withTaskGroup(of: String?.self) { g in
            for (h, p) in servers { g.addTask { await query(host: h, port: p, timeout: timeout) } }
            for await r in g { if let r { g.cancelAll(); return r } }
            return nil
        }
    }

    static func query(host: String, port: UInt16, timeout: TimeInterval) async -> String? {
        let params = NWParameters.udp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: params)
        var tid = [UInt8](repeating: 0, count: 12)
        for i in tid.indices { tid[i] = .random(in: 0...255) }
        let req = Data([0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42] + tid)
        let q = DispatchQueue(label: "stun")
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            var done = false
            func finish(_ v: String?) {
                q.async {
                    guard !done else { return }
                    done = true
                    conn.cancel()
                    c.resume(returning: v)
                }
            }
            conn.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    conn.send(content: req, completion: .contentProcessed { _ in })
                    conn.receiveMessage { data, _, _, _ in finish(data.flatMap { parse($0, tid: tid) }) }
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            conn.start(queue: q)
            q.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }

    /// 解析 Binding Success 里的 XOR-MAPPED-ADDRESS（或旧式 MAPPED-ADDRESS）
    static func parse(_ d: Data, tid: [UInt8]) -> String? {
        let b = [UInt8](d)
        guard b.count >= 20, b[0] == 0x01, b[1] == 0x01, Array(b[8..<20]) == tid else { return nil }
        var i = 20
        var fallback: String?
        while i + 4 <= b.count {
            let type = Int(b[i]) << 8 | Int(b[i + 1]), len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            let v = i + 4
            guard v + len <= b.count else { break }
            if len >= 8, b[v + 1] == 0x01 {   // IPv4
                let raw = Array(b[(v + 4)..<(v + 8)])
                if type == 0x0020 {
                    let cookie: [UInt8] = [0x21, 0x12, 0xA4, 0x42]
                    return zip(raw, cookie).map { String($0 ^ $1) }.joined(separator: ".")
                }
                if type == 0x0001 { fallback = raw.map(String.init).joined(separator: ".") }
            }
            i = v + ((len + 3) & ~3)
        }
        return fallback
    }
}
