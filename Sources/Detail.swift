// IP 详情：纯净度评估、IP 属性、路由追踪（只在打开详情页时查询）
import Cocoa

// MARK: - 纯净度与 IP 属性

struct RiskFlag: Identifiable, Sendable {
    var id: String { name }
    let name: String
    /// 未命中时显示的说法，例如「非机房」
    let okName: String
    /// true = 命中风险，false = 未命中，nil = 没有数据
    let hit: Bool?
    var label: String { hit == false ? okName : name }
}

struct Deduction: Identifiable, Sendable {
    let id = UUID()
    let reason: String
    let points: Int
}

struct IPDetail: Sendable {
    var ip: String
    var score: Int
    var flags: [RiskFlag]
    var deductions: [Deduction]
    var networkType: String?
    var risk: Int?
    var devices: Int?
    var cidr: String?
    var rir: String?
    var asnCountry: String?
    var geoCountry: String?
    var native: Bool?
    var reverse: String?
    var timezone: String?
    var sources: [String]
    var failed: [String]

    enum Level { case clean, good, fair, poor }
    var level: Level { score >= 85 ? .clean : score >= 70 ? .good : score >= 50 ? .fair : .poor }
    var levelName: String {
        switch level { case .clean: "纯净"; case .good: "良好"; case .fair: "一般"; case .poor: "较差" }
    }
}

enum DetailLookup {
    private struct IPAPI { var hosting = false, proxy = false, mobile = false; var reverse = "", timezone = "", countryCode = "" }
    private struct ProxyCheck { var proxy = false; var type = ""; var risk: Int?; var devices: Int? }
    private struct IP2L { var proxy = false; var countryCode = "" }
    private struct Guide { var cidr = "", country = "", rir = "" }

    private static func json(_ url: String) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        let (data, resp) = try await Lookup.session.data(from: u)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw URLError(.badServerResponse) }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return j
    }

    private static func ipAPI(_ ip: String) async -> IPAPI? {
        guard let j = try? await json("http://ip-api.com/json/\(ip)?fields=status,countryCode,timezone,reverse,mobile,proxy,hosting"),
              j["status"] as? String == "success" else { return nil }
        return IPAPI(hosting: j["hosting"] as? Bool ?? false, proxy: j["proxy"] as? Bool ?? false,
                     mobile: j["mobile"] as? Bool ?? false, reverse: j["reverse"] as? String ?? "",
                     timezone: j["timezone"] as? String ?? "", countryCode: j["countryCode"] as? String ?? "")
    }

    private static func proxyCheck(_ ip: String) async -> ProxyCheck? {
        guard let j = try? await json("https://proxycheck.io/v2/\(ip)?vpn=1&asn=1&risk=1"),
              let r = j[ip] as? [String: Any] else { return nil }
        let devices = (r["devices"] as? [String: Any])?["address"] as? Int
        return ProxyCheck(proxy: (r["proxy"] as? String)?.lowercased() == "yes",
                          type: r["type"] as? String ?? "", risk: r["risk"] as? Int, devices: devices)
    }

    private static func ip2location(_ ip: String) async -> IP2L? {
        guard let j = try? await json("https://api.ip2location.io/?ip=\(ip)"), j["ip"] != nil else { return nil }
        return IP2L(proxy: j["is_proxy"] as? Bool ?? false, countryCode: j["country_code"] as? String ?? "")
    }

    private static func ipGuide(_ ip: String) async -> Guide? {
        guard let j = try? await json("https://ip.guide/\(ip)"),
              let net = j["network"] as? [String: Any] else { return nil }
        let asys = net["autonomous_system"] as? [String: Any] ?? [:]
        return Guide(cidr: net["cidr"] as? String ?? "", country: asys["country"] as? String ?? "",
                     rir: asys["rir"] as? String ?? "")
    }

    static func networkTypeName(_ t: String) -> String? {
        switch t.lowercased() {
        case "": return nil
        case "residential": return "住宅宽带"
        case "wireless": return "移动网络"
        case "business": return "企业网络"
        case "hosting": return "数据中心"
        case "vpn": return "VPN"
        case "education", "edu": return "教育网"
        case "government": return "政府网络"
        default: return t
        }
    }

    /// 四个来源并行查询，任意一个失败不影响其它
    static func fetch(ip: String, geoCountry: String) async -> IPDetail? {
        async let a = ipAPI(ip)
        async let p = proxyCheck(ip)
        async let l = ip2location(ip)
        async let g = ipGuide(ip)
        let (ra, rp, rl, rg) = await (a, p, l, g)

        var sources: [String] = [], failed: [String] = []
        for (name, ok) in [("ip-api.com", ra != nil), ("proxycheck.io", rp != nil),
                           ("ip2location.io", rl != nil), ("ip.guide", rg != nil)] {
            if ok { sources.append(name) } else { failed.append(name) }
        }
        guard !sources.isEmpty else { return nil }

        let geo = !geoCountry.isEmpty ? geoCountry : (ra?.countryCode ?? rl?.countryCode ?? "")
        let asnCountry = rg?.country ?? ""
        let native: Bool? = asnCountry.isEmpty || geo.isEmpty ? nil : asnCountry.uppercased() == geo.uppercased()
        let pcType = rp?.type.lowercased() ?? ""

        var score = 100
        var deductions: [Deduction] = []
        func deduct(_ reason: String, _ points: Int) {
            guard points > 0 else { return }
            deductions.append(Deduction(reason: reason, points: points))
            score -= points
        }
        if ra?.hosting == true { deduct("ip-api.com 标记为机房 IP", 30) }
        else if pcType == "hosting" { deduct("proxycheck.io 判定为数据中心", 30) }
        if rp?.proxy == true { deduct("proxycheck.io 标记为代理", 20) }
        if ra?.proxy == true { deduct("ip-api.com 标记为代理", 15) }
        if rl?.proxy == true { deduct("ip2location.io 标记为代理", 10) }
        if pcType == "vpn" { deduct("proxycheck.io 判定为 VPN", 10) }
        if let r = rp?.risk, r > 0 { deduct("proxycheck.io 风险值 \(r)", Int((Double(r) * 0.3).rounded())) }
        if native == false { deduct("广播 IP：注册地和定位地不同", 5) }
        score = max(0, min(100, score))

        let hostingHit: Bool? = ra == nil && rp == nil ? nil : (ra?.hosting == true || pcType == "hosting")
        let proxyHit: Bool? = ra == nil && rp == nil && rl == nil ? nil
            : (ra?.proxy == true || rp?.proxy == true || rl?.proxy == true)
        let flags = [
            RiskFlag(name: "机房 IP", okName: "非机房", hit: hostingHit),
            RiskFlag(name: "代理标记", okName: "无代理标记", hit: proxyHit),
            RiskFlag(name: "VPN", okName: "非 VPN", hit: rp.map { _ in pcType == "vpn" }),
            RiskFlag(name: "广播 IP", okName: "原生 IP", hit: native.map { !$0 }),
            RiskFlag(name: "高风险", okName: "低风险", hit: rp?.risk.map { $0 >= 50 }),
        ]

        return IPDetail(
            ip: ip, score: score, flags: flags, deductions: deductions,
            networkType: networkTypeName(rp?.type ?? "") ?? (ra?.mobile == true ? "移动网络" : nil),
            risk: rp?.risk, devices: rp?.devices,
            cidr: rg?.cidr.isEmpty == false ? rg?.cidr : nil,
            rir: rg?.rir.isEmpty == false ? rg?.rir : nil,
            asnCountry: asnCountry.isEmpty ? nil : asnCountry,
            geoCountry: geo.isEmpty ? nil : geo,
            native: native,
            reverse: ra?.reverse.isEmpty == false ? ra?.reverse : nil,
            timezone: ra?.timezone.isEmpty == false ? ra?.timezone : nil,
            sources: sources, failed: failed)
    }
}

// MARK: - 路由追踪

struct Hop: Identifiable, Sendable {
    let ttl: Int
    var id: Int { ttl }
    var ip: String?
    var rtt: Double?
}

struct HopInfo: Sendable {
    var country = "", countryCode = "", city = "", isp = "", asNumber = 0, asName = ""
}

struct RouteSegment: Identifiable {
    enum Kind { case local, carrier, network, backbone, premium, destination, hidden }
    var id: Int { hops.first?.ttl ?? 0 }
    var kind: Kind
    var title: String
    var detail: String
    var tag: String?
    var countryCode: String
    var hops: [Hop]
    var rtt: Double? { hops.last(where: { $0.rtt != nil })?.rtt }
    var hopRange: String {
        guard let a = hops.first?.ttl, let b = hops.last?.ttl else { return "" }
        return a == b ? "第 \(a) 跳" : "第 \(a)–\(b) 跳"
    }
}

enum Route {
    /// 常见骨干网，premium 表示通常说的「精品线路」
    static let backbones: [Int: (name: String, premium: Bool)] = [
        4134: ("中国电信 163", false), 4809: ("中国电信 CN2", true), 23764: ("电信 CTGNet", true),
        4837: ("中国联通 169", false), 9929: ("联通 9929", true), 10099: ("联通国际 CUG", true),
        9808: ("中国移动 CMNET", false), 58453: ("中国移动国际 CMI", false), 58807: ("中国移动 CMIN2", true),
        2914: ("NTT", false), 3356: ("Lumen (Level 3)", false), 1299: ("Arelion (Telia)", false),
        174: ("Cogent", false), 6939: ("Hurricane Electric", false), 3491: ("PCCW", false),
        4637: ("Telstra", false), 6453: ("TATA", false), 2516: ("KDDI", false), 7473: ("SingTel", false),
        3257: ("GTT", false), 6461: ("Zayo", false), 9002: ("RETN", false), 6762: ("Telecom Italia Sparkle", false),
        4766: ("Korea Telecom", false), 3786: ("LG U+", false), 9318: ("SK Broadband", false),
        17676: ("SoftBank", false), 4713: ("NTT OCN", false), 7018: ("AT&T", false), 701: ("Verizon", false),
        4788: ("TM Net", false), 9304: ("HGC", false), 4760: ("HKT", false), 38019: ("中国移动香港", false),
    ]

    enum Scope { case lan, carrier, fakeIP, publicIP }

    static func scope(_ ip: String, ttl: Int) -> Scope {
        let o = ip.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return .publicIP }
        switch (o[0], o[1]) {
        case (192, 168), (169, 254): return .lan
        case (172, 16...31): return .lan
        case (10, _): return ttl <= 1 ? .lan : .carrier
        case (100, 64...127): return .carrier
        case (198, 18...19): return .fakeIP
        default: return .publicIP
        }
    }

    /// 把逐跳结果按网络合并成几段，超时的跳并入前一段
    static func segments(hops: [Hop], info: [String: HopInfo], target: String) -> [RouteSegment] {
        var out: [RouteSegment] = []
        var keys: [String] = []
        for h in hops.sorted(by: { $0.ttl < $1.ttl }) {
            guard let ip = h.ip else {
                if !out.isEmpty { out[out.count - 1].hops.append(h) }
                else {
                    out.append(RouteSegment(kind: .hidden, title: "未响应", detail: "这几跳不回应探测",
                                            tag: nil, countryCode: "", hops: [h]))
                    keys.append("hidden")
                }
                continue
            }
            let sc = scope(ip, ttl: h.ttl)
            let hi = info[ip]
            let key: String
            switch sc {
            case .lan: key = "lan"
            case .carrier: key = "carrier"
            case .fakeIP: key = "fake"
            case .publicIP: key = hi.map { "AS\($0.asNumber)" } ?? "ip:\(ip)"
            }
            if keys.last == key {
                out[out.count - 1].hops.append(h)
                continue
            }
            var seg: RouteSegment
            switch sc {
            case .lan:
                seg = RouteSegment(kind: .local, title: "局域网", detail: "路由器 \(ip)", tag: nil, countryCode: "", hops: [h])
            case .carrier:
                seg = RouteSegment(kind: .carrier, title: "运营商内部网络", detail: "内网地址 \(ip)", tag: nil, countryCode: "", hops: [h])
            case .fakeIP:
                seg = RouteSegment(kind: .carrier, title: "代理软件（TUN）", detail: "虚拟地址 \(ip)", tag: nil, countryCode: "", hops: [h])
            case .publicIP:
                if let hi {
                    let bb = backbones[hi.asNumber]
                    let name = bb?.name ?? (hi.isp.isEmpty ? hi.asName : hi.isp)
                    let country = hi.countryCode.isEmpty ? hi.country
                        : Lookup.countryName(code: hi.countryCode, fallback: hi.country)
                    let place = [country, hi.city].filter { !$0.isEmpty }
                        .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " ")
                    seg = RouteSegment(kind: bb == nil ? .network : (bb!.premium ? .premium : .backbone),
                                       title: name.isEmpty ? ip : name,
                                       detail: [place, hi.asNumber > 0 ? "AS\(hi.asNumber)" : ""]
                                           .filter { !$0.isEmpty }.joined(separator: " · "),
                                       tag: bb == nil ? nil : (bb!.premium ? "精品线路" : "骨干网"),
                                       countryCode: hi.countryCode, hops: [h])
                } else {
                    seg = RouteSegment(kind: .network, title: ip, detail: "正在查询归属…", tag: nil, countryCode: "", hops: [h])
                }
            }
            out.append(seg)
            keys.append(key)
        }
        if let i = out.lastIndex(where: { $0.hops.contains { $0.ip == target } }) {
            out[i].kind = .destination
            out[i].tag = "终点"
        }
        return out
    }

    /// 用 ip-api.com 批量接口查询每一跳的归属
    static func lookup(_ ips: [String]) async -> [String: HopInfo] {
        guard !ips.isEmpty,
              let url = URL(string: "http://ip-api.com/batch?fields=status,query,country,countryCode,city,isp,as,asname&lang=zh-CN"),
              let body = try? JSONSerialization.data(withJSONObject: Array(ips.prefix(100))) else { return [:] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (data, _) = try? await Lookup.session.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out: [String: HopInfo] = [:]
        for j in arr where j["status"] as? String == "success" {
            guard let ip = j["query"] as? String else { continue }
            let asField = j["as"] as? String ?? ""
            let num = Int(asField.split(separator: " ").first?.dropFirst(2) ?? "") ?? 0
            out[ip] = HopInfo(country: j["country"] as? String ?? "", countryCode: j["countryCode"] as? String ?? "",
                              city: j["city"] as? String ?? "", isp: j["isp"] as? String ?? "",
                              asNumber: num, asName: j["asname"] as? String ?? "")
        }
        return out
    }
}

/// 运行系统自带的 traceroute（不需要 root），逐跳回调
final class TraceRunner: @unchecked Sendable {
    private var process: Process?
    private let lock = NSLock()

    func start(target: String, onHop: @escaping @Sendable (Hop) -> Void,
               onDone: @escaping @Sendable (_ failed: Bool) -> Void) {
        cancel()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/traceroute")
        p.arguments = ["-n", "-q", "1", "-w", "1", "-m", "24", target]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        var buffer = Data()
        out.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty { fh.readabilityHandler = nil; return }
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...nl)
                if let hop = Self.parse(line) { onHop(hop) }
            }
        }
        p.terminationHandler = { proc in
            out.fileHandleForReading.readabilityHandler = nil
            onDone(proc.terminationReason != .exit || (proc.terminationStatus != 0 && proc.terminationStatus != 15))
        }
        lock.lock(); process = p; lock.unlock()
        do { try p.run() } catch { onDone(true) }
    }

    func cancel() {
        lock.lock(); let p = process; process = nil; lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    /// 「 5  1.2.3.4  9.457 ms」或「11  *」
    static func parse(_ line: String) -> Hop? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, let ttl = Int(parts[0]) else { return nil }
        if parts[1] == "*" { return Hop(ttl: ttl, ip: nil, rtt: nil) }
        let ip = String(parts[1])
        var rtt: Double?
        if let i = parts.firstIndex(of: "ms"), i > 0 { rtt = Double(parts[i - 1]) }
        return Hop(ttl: ttl, ip: ip, rtt: rtt)
    }
}

// MARK: - 详情页状态

@MainActor
final class DetailStore: ObservableObject {
    enum Tab { case purity, route }
    @Published var showing = false
    @Published var tab: Tab = .purity
    /// 菜单关闭时直接翻回正面，不播放动画
    var animateNextFlip = true

    @Published var ip: String?
    @Published var detail: IPDetail?
    @Published var loading = false
    @Published var loadFailed = false

    @Published var hops: [Hop] = []
    @Published var hopInfo: [String: HopInfo] = [:]
    @Published var tracing = false
    @Published var traceFinished = false
    @Published var traceFailed = false

    private var loadedAt: Date?
    private let runner = TraceRunner()

    var segments: [RouteSegment] {
        Route.segments(hops: hops, info: hopInfo, target: ip ?? "")
    }
    var reachedTarget: Bool { hops.contains { $0.ip == ip } }
    var usesFakeIP: Bool { hops.contains { $0.ip.map { Route.scope($0, ttl: 2) == .fakeIP } ?? false } }

    /// 打开详情页：换了 IP 或超过 10 分钟才重新查询
    func prepare(for info: IPInfo) {
        if ip != info.ip {
            runner.cancel()
            ip = info.ip
            detail = nil
            hops = []; hopInfo = [:]
            traceFinished = false; tracing = false; traceFailed = false
            loadedAt = nil
        }
        if detail == nil || (loadedAt.map { Date().timeIntervalSince($0) > 600 } ?? true) {
            load(info)
        }
        if !tracing && !traceFinished { startTrace() }
    }

    func reload(_ info: IPInfo) {
        load(info)
        startTrace()
    }

    private func load(_ info: IPInfo) {
        guard !loading else { return }
        loading = true
        loadFailed = false
        let ip = info.ip, cc = info.countryCode
        Task { @MainActor in
            let d = await DetailLookup.fetch(ip: ip, geoCountry: cc)
            guard self.ip == ip else { return }
            self.loading = false
            if let d { self.detail = d; self.loadedAt = Date() } else { self.loadFailed = self.detail == nil }
        }
    }

    func startTrace() {
        guard let target = ip else { return }
        hops = []
        tracing = true
        traceFinished = false
        traceFailed = false
        runner.start(target: target, onHop: { hop in
            Task { @MainActor in
                guard self.ip == target, self.tracing else { return }
                self.hops.removeAll { $0.ttl == hop.ttl }
                self.hops.append(hop)
                self.hops.sort { $0.ttl < $1.ttl }
            }
        }, onDone: { failed in
            Task { @MainActor in
                guard self.ip == target else { return }
                self.tracing = false
                self.traceFinished = true
                self.traceFailed = failed && self.hops.isEmpty
                let ips = self.hops.compactMap(\.ip).filter {
                    Route.scope($0, ttl: 2) == .publicIP && self.hopInfo[$0] == nil
                }
                let info = await Route.lookup(ips)
                guard self.ip == target else { return }
                self.hopInfo.merge(info) { $1 }
            }
        })
    }

    func cancelTrace() {
        runner.cancel()
        tracing = false
    }
}
