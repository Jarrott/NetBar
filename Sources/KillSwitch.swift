// 安全防护：危险出口时通过 pf 断开本机出站网络，手动恢复放行
import Cocoa

// MARK: - 防护设置

enum Guard {
    static let d = UserDefaults.standard

    /// 可勾选的常见地区（国家/地区代码）
    static let presetRegions: [(code: String, name: String)] = [
        ("CN", "中国大陆"), ("HK", "香港"), ("MO", "澳门"), ("TW", "台湾"),
        ("KP", "朝鲜"), ("MM", "缅甸"), ("RU", "俄罗斯"), ("IR", "伊朗"), ("BY", "白俄罗斯"),
        ("US", "美国"), ("JP", "日本"), ("SG", "新加坡"), ("KR", "韩国"),
    ]

    static var enabled: Bool {
        get { d.object(forKey: "guard.enabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "guard.enabled") }
    }
    static var blockHosting: Bool {
        get { d.object(forKey: "guard.hosting") as? Bool ?? true }
        set { d.set(newValue, forKey: "guard.hosting") }
    }
    static var blockProxyFlag: Bool {
        get { d.bool(forKey: "guard.proxyFlag") }
        set { d.set(newValue, forKey: "guard.proxyFlag") }
    }
    static var blockUnknown: Bool {
        get { d.bool(forKey: "guard.unknown") }
        set { d.set(newValue, forKey: "guard.unknown") }
    }
    /// 默认直接断网的地区：中国大陆、朝鲜、缅甸
    static let defaultRegions = ["CN", "KP", "MM"]

    /// 用户取消过自动安装或主动卸载过组件：之后启动时不再自动弹密码框
    static var installDeclined: Bool {
        get { d.bool(forKey: "guard.installDeclined") }
        set { d.set(newValue, forKey: "guard.installDeclined") }
    }

    /// 危险地区也按运营商（ASN）的注册国家判断：地址在泰国、运营商注册在缅甸，也算缅甸（默认开）
    static var checkASNCountry: Bool {
        get { d.object(forKey: "guard.asnCountry") as? Bool ?? true }
        set { d.set(newValue, forKey: "guard.asnCountry") }
    }

    /// 自动断网后定时短暂放行、检测出口，安全就自动恢复（默认开；手动断网不自动检测）
    static var autoRecover: Bool {
        get { d.object(forKey: "guard.autoRecover") as? Bool ?? true }
        set { d.set(newValue, forKey: "guard.autoRecover") }
    }

    /// 当前的断网是用户手动点的（重启 NetBar 后也要知道，避免自动恢复）
    static var manualBlock: Bool {
        get { d.bool(forKey: "guard.manualBlock") }
        set { d.set(newValue, forKey: "guard.manualBlock") }
    }

    /// 自动检测的间隔：第 1 次 1 分钟后，第 2 次再过 2 分钟，之后每 5 分钟
    static func autoRecoverDelay(attempt: Int) -> TimeInterval {
        [60, 120, 300][min(attempt, 2)]
    }

    // MARK: 可信出口 / 锁定出口

    /// 锁定：只允许可信出口（按 ASN），其他一律断网
    static var lockEnabled: Bool {
        get { d.bool(forKey: "guard.lock") }
        set { d.set(newValue, forKey: "guard.lock") }
    }

    /// 可信出口网络：ASN 号 → 名称。可信出口不会触发断网，也不检查其他条件
    static var allowedExits: [String: String] {
        get { d.dictionary(forKey: "guard.allowedExits") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "guard.allowedExits") }
    }

    static var lockActive: Bool { lockEnabled && !allowedExits.isEmpty }
    static let lockReasonPrefix = "不在可信的出口网络"

    /// 把出口所在的网络加进可信列表；拿不到 ASN 时返回 false
    @discardableResult
    static func allow(_ info: IPInfo) -> Bool {
        guard let n = NetworkCheck.asnNumber(info.asn) else { return false }
        var m = allowedExits
        let name = NetworkCheck.asnName(info.asn)
        m[String(n)] = name.isEmpty ? info.isp : name
        allowedExits = m
        return true
    }

    static func isAllowed(_ info: IPInfo) -> Bool {
        NetworkCheck.asnNumber(info.asn).map { allowedExits[String($0)] != nil } ?? false
    }

    /// 卡片上显示的触发条件摘要，例如「机房 IP · 中国大陆、朝鲜、缅甸」
    static var summary: String {
        if lockActive {
            return "锁定出口：" + allowedExits.sorted { $0.key < $1.key }.map { $0.value }.joined(separator: "、")
        }
        var parts: [String] = []
        if blockHosting { parts.append("机房 IP") }
        if blockProxyFlag { parts.append("代理标记") }
        if blockUnknown { parts.append("未知类型") }
        let names = regions.map { code in
            presetRegions.first { $0.code == code }?.name ?? Lookup.countryName(code: code, fallback: code)
        }
        if !names.isEmpty { parts.append(names.joined(separator: "、")) }
        if !allowedExits.isEmpty { parts.append("可信 \(allowedExits.count) 个网络") }
        return parts.isEmpty ? "未设置触发条件" : parts.joined(separator: " · ")
    }

    static var regions: [String] {
        get { d.stringArray(forKey: "guard.regions") ?? defaultRegions }
        set { d.set(newValue.map { $0.uppercased() }, forKey: "guard.regions") }
    }

    /// 返回断网原因；安全则返回 nil
    static func dangerReason(_ info: IPInfo) -> String? {
        guard enabled else { return nil }
        if isAllowed(info) { return nil }   // 可信出口：不检查其他条件
        if lockActive {
            let net = info.asn.isEmpty ? (info.isp.isEmpty ? "未知网络" : info.isp) : info.asn
            return "\(lockReasonPrefix)：\(net)"
        }
        if !info.countryCode.isEmpty, regions.contains(info.countryCode.uppercased()) {
            return "危险地区：\(info.country)"
        }
        if checkASNCountry, !info.asnCountry.isEmpty, regions.contains(info.asnCountry) {
            let name = presetRegions.first { $0.code == info.asnCountry }?.name
                ?? Lookup.countryName(code: info.asnCountry, fallback: info.asnCountry)
            let asn = NetworkCheck.asnNumber(info.asn).map { "AS\($0)" } ?? "运营商"
            return "运营商注册在\(name)（\(asn)）"
        }
        if blockHosting && info.kind == .hosting {
            let who = NetworkCheck.asnName(info.asn).isEmpty ? info.isp : NetworkCheck.asnName(info.asn)
            return "机房 IP（\(who)）"
        }
        if blockProxyFlag && info.isProxy { return "被标记为代理 / VPN 的 IP" }
        if blockUnknown && info.kind == .unknown { return "类型未知的 IP" }
        return nil
    }
}

// MARK: - 断网组件（root 助手 + sudoers 规则）

enum KillSwitch {
    static let helperPath = "/Library/PrivilegedHelperTools/local.netbar.pf"

    enum State { case blocked, open, notInstalled }

    /// 通过 sudo -n 调用助手，不会弹密码框；未安装时返回 nil
    static func runHelper(_ arg: String) -> String? {
        guard FileManager.default.isExecutableFile(atPath: helperPath) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", helperPath, arg]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func status() -> State {
        switch runHelper("status") {
        case "blocked": return .blocked
        case "open": return .open
        default: return .notInstalled
        }
    }

    static func block() -> Bool { runHelper("block") == "blocked" }

    static var bundledHelper: String? { Bundle.main.path(forResource: "netbar-pf", ofType: "sh") }

    /// 已安装的助手是否和当前 App 自带的版本一致（App 更新后需要重新安装）
    static func helperUpToDate() -> Bool {
        guard let b = bundledHelper,
              let installed = FileManager.default.contents(atPath: helperPath),
              let bundled = FileManager.default.contents(atPath: b) else { return false }
        return installed == bundled
    }
    static func unblock() -> Bool { runHelper("unblock") == "open" }

    /// 弹出系统管理员授权框，安装或卸载断网组件
    static func runInstaller(install: Bool) -> String? {
        guard let script = Bundle.main.path(forResource: "install-helper", ofType: "sh") else {
            return "找不到安装脚本，请使用 build.sh 打包的 NetBar.app"
        }
        func q(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        var cmd = "\"/bin/sh \" & quoted form of \(q(script))"
        cmd += install ? " & \" install \" & quoted form of \(q(NSUserName()))" : " & \" uninstall\""
        let prompt = install
            ? "NetBar 要安装网络组件：出口 IP 命中危险条件时自动断网，以及控制 WebRTC。只需授权这一次。"
            : "NetBar 要卸载断网组件。"
        let source = "do shell script \(cmd) with prompt \(q(prompt)) with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err {
            if (err[NSAppleScript.errorNumber] as? Int) == -128 { return "已取消" }
            return err[NSAppleScript.errorMessage] as? String ?? "未知错误"
        }
        return nil
    }
}

// MARK: - 内网 IP

struct LocalAddress: Identifiable, Equatable {
    var id: String { iface + address }
    let iface: String
    let address: String
    let isIPv6: Bool
}

enum LocalNet {
    /// 物理 / 常见网卡上的内网地址（跳过回环、链路本地、VPN 隧道的虚拟地址）
    static func addresses() -> [LocalAddress] {
        var result: [LocalAddress] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            let flags = Int32(ifa.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = ifa.ifa_addr else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("pdp_ip") else { continue }
            let family = addr.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            var s = String(cString: host)
            if let pct = s.firstIndex(of: "%") { s = String(s[..<pct]) }
            let v6 = family == UInt8(AF_INET6)
            if v6 && (s.lowercased().hasPrefix("fe80") || !(s.lowercased().hasPrefix("fd") || s.lowercased().hasPrefix("fc"))) {
                continue   // IPv6 只显示局域网 ULA 地址（fd/fc 开头），公网 IPv6 不算内网
            }
            result.append(LocalAddress(iface: name, address: s, isIPv6: v6))
        }
        return result.sorted { ($0.isIPv6 ? 1 : 0, $0.iface) < ($1.isIPv6 ? 1 : 0, $1.iface) }
    }
}
