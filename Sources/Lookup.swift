// 数据模型、出口信息查询、偏好设置
import Cocoa
import Network
import SystemConfiguration
import ServiceManagement

// MARK: - 数据模型

enum NetKind: String {
    case residential = "家宽"
    case mobile = "移动"
    case hosting = "机房"
    case unknown = "未知"

    var color: NSColor {
        switch self {
        case .residential: return NSColor(srgbRed: 0.20, green: 0.70, blue: 0.40, alpha: 1)
        case .mobile:      return NSColor(srgbRed: 0.22, green: 0.52, blue: 0.96, alpha: 1)
        case .hosting:     return NSColor(srgbRed: 0.95, green: 0.55, blue: 0.15, alpha: 1)
        case .unknown:     return NSColor(srgbRed: 0.55, green: 0.55, blue: 0.58, alpha: 1)
        }
    }

    var symbol: String {
        switch self {
        case .residential: return "house.fill"
        case .mobile:      return "antenna.radiowaves.left.and.right"
        case .hosting:     return "server.rack"
        case .unknown:     return "questionmark.circle.fill"
        }
    }
}

struct IPInfo: Equatable {
    var ip: String
    var country: String
    var countryCode: String
    var region: String
    var city: String
    var isp: String
    var org: String
    var asn: String
    var kind: NetKind
    var isProxy: Bool
    var source: String
    /// 几个数据源对国家的判断互相矛盾，没有多数结论
    var locationDisputed = false
    /// 各数据源对位置的判断，例如「ip-api 美国 · ipwho.is 泰国 · ip.guide 泰国」；全部一致时为 nil
    var locationNote: String?
    /// 国家是按多数数据源校正过的（和主数据源不同）
    var locationCorrected = false
    /// 运营商（ASN）的注册国家，例如 MM；查不到时为空
    var asnCountry = ""
    /// 判成机房的依据，例如「ASN 名称含 IDC」
    var kindReason: String?
}

struct HistoryEntry: Identifiable {
    let id = UUID()
    let date: Date
    let info: IPInfo
}

// MARK: - 查询

enum Lookup {
    static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 10
        cfg.httpAdditionalHeaders = ["User-Agent": "NetBar/1.0"]
        return URLSession(configuration: cfg)
    }()

    /// 每次都新建连接再请求，用完就释放。
    /// 代理软件切换节点后，已经建立的连接还会走旧节点，复用连接会查到旧的出口 IP。
    static func freshData(from url: URL, timeout: TimeInterval = 8) async throws -> (Data, URLResponse) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 2
        cfg.httpAdditionalHeaders = ["User-Agent": "NetBar/1.0", "Connection": "close"]
        let s = URLSession(configuration: cfg)
        defer { s.finishTasksAndInvalidate() }
        return try await s.data(from: url)
    }

    /// 快速检测用：只取出口 IP，几百字节、没有次数限制。返回（来源, IP）
    static func quickIP() async -> (source: String, ip: String)? {
        var sources: [(String, String)] = [
            ("cloudflare", "https://www.cloudflare.com/cdn-cgi/trace"),
            ("ipify", "https://api.ipify.org"),
        ]
        // 调试用：NETBAR_DEBUG_QUICK_URL 指向一个返回纯文本 IP 的地址，用来模拟切换节点
        if let u = ProcessInfo.processInfo.environment["NETBAR_DEBUG_QUICK_URL"] { sources = [("debug", u)] }
        for (name, u) in sources {
            guard let (data, resp) = try? await freshData(from: URL(string: u)!, timeout: 3),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else { continue }
            let ip = name == "cloudflare"
                ? text.split(separator: "\n").first { $0.hasPrefix("ip=") }.map { String($0.dropFirst(3)) }
                : text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let ip, !ip.isEmpty, ip.count <= 45 { return (name, ip) }
        }
        return nil
    }

    // 机房/云厂商关键字，用于兜底判断（主接口的 hosting 字段漏判时也会补上）
    static let hostingKeywords = [
        "hosting", "cloud", "data center", "datacenter", "server", "vps", "colocation",
        "amazon", "aws", "google cloud", "microsoft", "azure", "oracle", "alibaba", "aliyun",
        "tencent", "huawei", "digitalocean", "linode", "akamai", "vultr", "choopa", "ovh",
        "hetzner", "contabo", "leaseweb", "m247", "cogent", "zenlayer", "dmit", "bandwagon",
        "it7", "racknerd", "colocrossing", "cloudflare", "fastly", "gcore", "kamatera",
        "scaleway", "upcloud", "hostinger", "psychz", "quadranet", "multacom", "datacamp",
        "constant company", "g-core",   // Vultr、G-Core 的 ASN 名称
    ]

    static func guessHosting(_ texts: [String]) -> Bool { hostingKeyword(texts) != nil }

    /// 命中的机房关键词。IDC（数据中心）按整词匹配，避免误伤包含这几个字母的名字
    static func hostingKeyword(_ texts: [String]) -> String? {
        let s = texts.joined(separator: " ").lowercased()
        if let k = hostingKeywords.first(where: { s.contains($0) }) { return k }
        let words = s.split { !$0.isLetter && !$0.isNumber }
        if words.contains("idc") { return "idc" }
        return nil
    }

    static func countryName(code: String, fallback: String) -> String {
        if !code.isEmpty,
           let name = Locale(identifier: "zh_Hans_CN").localizedString(forRegionCode: code) {
            return name
        }
        return fallback
    }

    /// 主接口 ip-api.com（免费、无需 key、带 hosting/mobile/proxy 标记，限 45 次/分钟）
    static func ipAPI() async throws -> IPInfo {
        let url = URL(string: "http://ip-api.com/json/?lang=zh-CN&fields=status,message,country,countryCode,regionName,city,isp,org,as,mobile,proxy,hosting,query")!
        let (data, _) = try await freshData(from: url)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (j["status"] as? String) == "success" else {
            throw URLError(.badServerResponse)
        }
        let isp = j["isp"] as? String ?? ""
        let org = j["org"] as? String ?? ""
        let asn = j["as"] as? String ?? ""
        let hosting = (j["hosting"] as? Bool) ?? false
        let mobile = (j["mobile"] as? Bool) ?? false
        let kind: NetKind
        var reason: String?
        if mobile { kind = .mobile }
        // 关键词兜底只看 ASN 名称（实际在用这段地址的运营商）。
        // isp / org 常常是地址的登记公司：例如 Cogent 把 38.x 的地址租给亚洲的家宽运营商，
        // 看登记公司会把这些家宽 IP 误判成机房。
        else if hosting { kind = .hosting; reason = "ip-api 标记为机房" }
        else if let k = hostingKeyword([asn]) { kind = .hosting; reason = "ASN 名称含「\(k.uppercased() == "IDC" ? "IDC（数据中心）" : k)」" }
        else { kind = .residential }
        let code = j["countryCode"] as? String ?? ""
        return IPInfo(
            ip: j["query"] as? String ?? "?",
            country: (j["country"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? countryName(code: code, fallback: "未知"),
            countryCode: code,
            region: j["regionName"] as? String ?? "",
            city: j["city"] as? String ?? "",
            isp: isp, org: org, asn: asn,
            kind: kind,
            isProxy: (j["proxy"] as? Bool) ?? false,
            source: "ip-api.com",
            kindReason: reason
        )
    }

    /// 备用接口 ipwho.is（HTTPS，没有线路类型字段，只能按 ISP 名称推断）
    static func ipWhoIs() async throws -> IPInfo {
        let url = URL(string: "https://ipwho.is/?lang=zh-CN")!
        let (data, _) = try await freshData(from: url)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (j["success"] as? Bool) == true else {
            throw URLError(.badServerResponse)
        }
        let conn = j["connection"] as? [String: Any] ?? [:]
        let isp = conn["isp"] as? String ?? ""
        let org = conn["org"] as? String ?? ""
        let asnNum = conn["asn"].map { "\($0)" } ?? ""
        let asn = asnNum.isEmpty ? "" : "AS\(asnNum) \(org)"
        let code = j["country_code"] as? String ?? ""
        return IPInfo(
            ip: j["ip"] as? String ?? "?",
            country: (j["country"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? countryName(code: code, fallback: "未知"),
            countryCode: code,
            region: j["region"] as? String ?? "",
            city: j["city"] as? String ?? "",
            isp: isp, org: org, asn: asn,
            kind: guessHosting([org]) ? .hosting : .unknown,   // org 是 ASN 的运营商；isp、domain 可能是登记公司
            isProxy: false,
            source: "ipwho.is",
            kindReason: hostingKeyword([org]).map { "ASN 名称含「\($0)」" }
        )
    }

    static func fetch() async throws -> IPInfo {
        let info: IPInfo
        do { info = try await ipAPI() }
        catch { info = try await ipWhoIs() }
        // 位置交叉校验和运营商分析并行，都按 IP / ASN 缓存，只有遇到新出口时才真正查询
        async let located = LocationCheck.apply(to: info)
        async let profile = NetworkCheck.profile(asn: info.asn)
        async let tags = NetworkCheck.asnNumber(info.asn).asyncMap { await ASNTags.shared.tags(for: $0) }
        return NetworkCheck.merge(await located, await profile, tags: await tags ?? nil)
    }
}

// MARK: - 运营商分析

/// 用 ip.guide 的 ASN 数据分析「实际在用这段地址的运营商」：
/// - 注册国家：用来和危险地区比较（地址在泰国、运营商注册在缅甸这种情况）
/// - IP 租赁网络：只宣告零散的 /24 小段，而且来自好几个毫不相干的地址大段（美国、欧洲、非洲…租来的），
///   这是卖「原生 IP」、VPS、代理的网络的典型特征；正常的宽带运营商用的是自己的整块地址
/// 每个 ASN 只查一次，缓存 24 小时
enum NetworkCheck {
    struct Profile: Sendable {
        let country: String
        let name: String      // 完整的 ASN 名称，例如「JASTEL-NETWORK-IDC - JasTel Network」，比 ip-api 给的更全
        let leased: String?   // 判成 IP 租赁网络时的说明
    }

    private actor Cache {
        var items: [Int: (Profile, Date)] = [:]
        func get(_ n: Int) -> Profile? {
            guard let (p, t) = items[n], Date().timeIntervalSince(t) < 24 * 3600 else { return nil }
            return p
        }
        func set(_ n: Int, _ p: Profile) {
            if items.count > 200 { items.removeAll() }
            items[n] = (p, Date())
        }
    }
    private static let cache = Cache()

    /// 「AS133524 Global Technology」→ 133524
    static func asnNumber(_ s: String) -> Int? {
        guard let r = s.range(of: #"AS(\d+)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return Int(s[r].dropFirst(2))
    }

    /// 「AS133524 Global Technology Co., Ltd.」→「Global Technology Co., Ltd.」
    static func asnName(_ s: String) -> String {
        guard let r = s.range(of: #"^AS\d+\s*"#, options: [.regularExpression, .caseInsensitive]) else { return s }
        return String(s[r.upperBound...])
    }

    static func profile(asn: String) async -> Profile? {
        guard let n = asnNumber(asn) else { return nil }
        if let p = await cache.get(n) { return p }
        guard let url = URL(string: "https://ip.guide/AS\(n)"),
              let (data, _) = try? await Lookup.freshData(from: url, timeout: 5),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let v4 = (j["routes"] as? [String: Any])?["v4"] as? [String] ?? []
        let p = Profile(country: (j["country"] as? String ?? "").uppercased(),
                        name: j["name"] as? String ?? "", leased: leasedReason(v4))
        await cache.set(n, p)
        return p
    }

    /// 至少 8 段、九成以上是 /24 或更小、分散在 4 个以上不同的 /8 地址大段
    static func leasedReason(_ prefixes: [String]) -> String? {
        let lens = prefixes.compactMap { $0.split(separator: "/").last.flatMap { Int($0) } }
        guard prefixes.count >= 8, lens.count == prefixes.count else { return nil }
        let small = lens.filter { $0 >= 24 }.count
        let blocks = Set(prefixes.compactMap { $0.split(separator: ".").first }).count
        guard Double(small) / Double(lens.count) >= 0.9, blocks >= 4 else { return nil }
        return "IP 租赁网络：\(prefixes.count) 个零散小段，来自 \(blocks) 个不同的地址大段"
    }

    /// 综合判断线路类型。和 ping0.cc 一样「要有证据才算家宽」：
    /// ip-api 的机房 / 移动标记、ASN 名称、IP 租赁网络特征之外，再看 bgp.tools 对这个运营商的分类，
    /// 只有被认定为家庭宽带（或卫星、商业宽带）的才算家宽，被认定为移动网络的算移动，其余算机房。
    static func merge(_ info: IPInfo, _ p: Profile?, tags: Set<String>?) -> IPInfo {
        var out = info
        if let p { out.asnCountry = p.country }
        guard out.kind == .residential || out.kind == .unknown else { return out }
        if let p, let k = Lookup.hostingKeyword([p.name]) {
            out.kind = .hosting
            out.kindReason = "ASN 名称（\(p.name)）含「\(k.uppercased() == "IDC" ? "IDC（数据中心）" : k)」"
            return out
        }
        if let r = p?.leased {
            out.kind = .hosting
            out.kindReason = r
            return out
        }
        guard let tags else { return out }   // 分类数据暂时拿不到：保留原来的判断
        let home = tags.contains("dsl") || tags.contains("satnet")
        let mobile = tags.contains("mobile")
        let business = tags.contains("biznet") || tags.contains("corp")
        let server = tags.contains("vpsh") || tags.contains("vpn") || tags.contains("cdn")
        if home {
            out.kind = .residential
            out.kindReason = "bgp.tools：家庭宽带运营商"
        } else if mobile {
            out.kind = .mobile
            out.kindReason = "bgp.tools：移动运营商"
        } else if server {
            out.kind = .hosting
            out.kindReason = "bgp.tools：服务器托管 / VPN 网络"
        } else if business {
            out.kind = .residential
            out.kindReason = "bgp.tools：商业宽带"
        } else {
            out.kind = .hosting
            out.kindReason = "不是已知的家庭宽带或移动运营商（bgp.tools 没有收录为接入网络）"
        }
        return out
    }
}

// MARK: - 运营商分类（bgp.tools）

/// bgp.tools 给运营商（ASN）打的分类标签：家庭宽带、移动、商业宽带、服务器托管、VPN、CDN 等。
/// 下载公开的标签列表（共约 300 KB）保存在本地，每周更新一次；查询时不会把出口 IP 发给 bgp.tools。
actor ASNTags {
    static let shared = ASNTags()
    static let tagNames = ["dsl", "mobile", "satnet", "biznet", "corp", "vpsh", "vpn", "cdn"]

    private var table: [Int: Set<String>]?
    private var updatedAt: Date?
    private var lastAttempt: Date?
    private var loading: Task<[Int: Set<String>]?, Never>?

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "local.netbar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("asn-tags.json")
    }

    /// 这个运营商的标签；分类数据拿不到时返回 nil（不要据此判断）
    func tags(for asn: Int) async -> Set<String>? {
        guard let t = await load() else { return nil }
        return t[asn] ?? []
    }

    private func load() async -> [Int: Set<String>]? {
        if table == nil { readCache() }
        if let t = table, let d = updatedAt, Date().timeIntervalSince(d) < 7 * 86400 { return t }
        // 需要更新：下载失败时继续用旧数据，一小时后再试
        if let a = lastAttempt, Date().timeIntervalSince(a) < 3600 { return table }
        if let loading { return await loading.value ?? table }
        lastAttempt = Date()
        let task = Task { await Self.download() }
        loading = task
        let fresh = await task.value
        loading = nil
        if let fresh {
            table = fresh
            updatedAt = Date()
            writeCache(fresh)
        }
        return table
    }

    private static func download() async -> [Int: Set<String>]? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        // bgp.tools 要求 User-Agent 写明是哪个程序
        cfg.httpAdditionalHeaders = ["User-Agent": "NetBar/\(Updater.currentVersion) (+https://github.com/\(Updater.repo))"]
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        var table: [Int: Set<String>] = [:]
        for tag in tagNames {
            guard let url = URL(string: "https://bgp.tools/tags/\(tag).csv"),
                  let (data, resp) = try? await session.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let text = String(data: data, encoding: .utf8) else { return nil }
            var count = 0
            for line in text.split(whereSeparator: \.isNewline) {
                guard line.hasPrefix("AS"), let n = Int(line.dropFirst(2).prefix { $0.isNumber }) else { continue }
                table[n, default: []].insert(tag)
                count += 1
            }
            if tag == "dsl" && count < 1000 { return nil }   // 数据明显不完整就不用，免得把宽带误判成机房
        }
        return table
    }

    private func readCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ts = j["updated"] as? Double,
              let raw = j["tags"] as? [String: [String]] else { return }
        var t: [Int: Set<String>] = [:]
        for (k, v) in raw { if let n = Int(k) { t[n] = Set(v) } }
        table = t
        updatedAt = Date(timeIntervalSince1970: ts)
    }

    private func writeCache(_ t: [Int: Set<String>]) {
        var raw: [String: [String]] = [:]
        for (k, v) in t { raw[String(k)] = v.sorted() }
        let j: [String: Any] = ["updated": Date().timeIntervalSince1970, "tags": raw]
        if let data = try? JSONSerialization.data(withJSONObject: j) { try? data.write(to: Self.cacheURL) }
    }
}

extension Optional {
    func asyncMap<T>(_ f: (Wrapped) async -> T) async -> T? {
        guard let v = self else { return nil }
        return await f(v)
    }
}

// MARK: - 位置交叉校验

/// 出租、转让的地址段，登记信息和实际位置常常不一致（例如登记在美国、实际在泰国使用），
/// 只看一家数据库容易出错。遇到新 IP 时再问 ipwho.is 和 ip.guide，三家按多数决定国家。
/// 每个 IP 只查一次，结果缓存 12 小时。
enum LocationCheck {
    struct Verdict: Sendable {
        let code: String          // 多数结论；没有多数时为空
        let region: String
        let city: String
        let note: String?         // 有分歧时列出各家判断
        let disputed: Bool
    }

    private actor Cache {
        var items: [String: (Verdict, Date)] = [:]
        func get(_ ip: String) -> Verdict? {
            guard let (v, t) = items[ip], Date().timeIntervalSince(t) < 12 * 3600 else { return nil }
            return v
        }
        func set(_ ip: String, _ v: Verdict) {
            if items.count > 200 { items.removeAll() }
            items[ip] = (v, Date())
        }
    }
    private static let cache = Cache()

    static func apply(to info: IPInfo) async -> IPInfo {
        guard !info.ip.isEmpty, info.ip != "?" else { return info }
        let verdict: Verdict
        if let v = await cache.get(info.ip) {
            verdict = v
        } else {
            guard let v = await check(info) else { return info }   // 另外两家都没响应：不校正，下次再查
            await cache.set(info.ip, v)
            verdict = v
        }
        var out = info
        out.locationNote = verdict.note
        out.locationDisputed = verdict.disputed
        if !verdict.code.isEmpty, verdict.code.uppercased() != info.countryCode.uppercased() {
            out.countryCode = verdict.code
            out.country = Lookup.countryName(code: verdict.code, fallback: verdict.code)
            out.region = verdict.region
            out.city = verdict.city
            out.locationCorrected = true
        }
        return out
    }

    private struct Vote { let source: String; let code: String; let region: String; let city: String }

    private static func check(_ info: IPInfo) async -> Verdict? {
        async let who = info.source == "ipwho.is" ? nil : ipWhoIs(info.ip)
        async let guide = ipGuide(info.ip)
        let others = [await who, await guide].compactMap { $0 }
        guard !others.isEmpty else { return nil }

        let votes = [Vote(source: info.source.replacingOccurrences(of: ".com", with: ""),
                          code: info.countryCode.uppercased(), region: info.region, city: info.city)] + others
        var counts: [String: Int] = [:]
        for v in votes where !v.code.isEmpty { counts[v.code, default: 0] += 1 }
        let top = counts.max { $0.value < $1.value }
        let unanimous = counts.count <= 1
        let note = unanimous ? nil : votes.map {
            "\($0.source) \($0.code.isEmpty ? "未知" : Lookup.countryName(code: $0.code, fallback: $0.code))"
        }.joined(separator: " · ")

        guard let top, top.value >= 2 else {
            return Verdict(code: "", region: "", city: "", note: note, disputed: !unanimous)
        }
        // 多数结论：地区、城市取第一个投给它的数据源（主数据源优先）
        let pick = votes.first { $0.code == top.key }!
        return Verdict(code: top.key, region: pick.region, city: pick.city, note: note, disputed: false)
    }

    private static func ipWhoIs(_ ip: String) async -> Vote? {
        guard let url = URL(string: "https://ipwho.is/\(ip)?lang=zh-CN"),
              let (data, _) = try? await Lookup.freshData(from: url, timeout: 4),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (j["success"] as? Bool) == true,
              let code = j["country_code"] as? String, !code.isEmpty else { return nil }
        return Vote(source: "ipwho.is", code: code.uppercased(),
                    region: j["region"] as? String ?? "", city: j["city"] as? String ?? "")
    }

    private static func ipGuide(_ ip: String) async -> Vote? {
        guard let url = URL(string: "https://ip.guide/\(ip)"),
              let (data, _) = try? await Lookup.freshData(from: url, timeout: 4),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let loc = j["location"] as? [String: Any],
              let name = loc["country"] as? String,
              let code = regionCode(englishName: name) else { return nil }
        return Vote(source: "ip.guide", code: code, region: "", city: loc["city"] as? String ?? "")
    }

    /// ip.guide 只给英文国家名，换成两位代码
    private static let codesByName: [String: String] = {
        let en = Locale(identifier: "en_US")
        var m: [String: String] = [:]
        for code in Locale.Region.isoRegions.map(\.identifier) where code.count == 2 {
            if let n = en.localizedString(forRegionCode: code) { m[n.lowercased()] = code }
        }
        // 常见的另一种写法
        for (n, c) in [("united states of america", "US"), ("south korea", "KR"), ("korea, republic of", "KR"),
                       ("russian federation", "RU"), ("viet nam", "VN"), ("taiwan, province of china", "TW"),
                       ("hong kong sar china", "HK"), ("macao sar china", "MO"), ("myanmar", "MM"), ("burma", "MM")] {
            m[n] = c
        }
        return m
    }()

    static func regionCode(englishName: String) -> String? {
        codesByName[englishName.lowercased()]
    }
}

// MARK: - 设置

enum Prefs {
    static let d = UserDefaults.standard
    static var interval: TimeInterval {
        get { let v = d.double(forKey: "interval"); return v > 0 ? v : 30 }
        set { d.set(newValue, forKey: "interval") }
    }
    static var showFlag: Bool {
        get { d.bool(forKey: "showFlag") }
        set { d.set(newValue, forKey: "showFlag") }
    }
    static var showCity: Bool {
        get { d.bool(forKey: "showCity") }
        set { d.set(newValue, forKey: "showCity") }
    }
    static var showIP: Bool {
        get { d.bool(forKey: "showIP") }
        set { d.set(newValue, forKey: "showIP") }
    }
    /// 每 3 秒快速检查一次出口 IP，变了立即完整检测（默认开）
    static var quickCheck: Bool {
        get { d.object(forKey: "quickCheck") as? Bool ?? true }
        set { d.set(newValue, forKey: "quickCheck") }
    }
    static var notifyOnChange: Bool {
        get { d.bool(forKey: "notifyOnChange") }
        set { d.set(newValue, forKey: "notifyOnChange") }
    }
}

func flagEmoji(_ code: String) -> String {
    let base: UInt32 = 0x1F1E6
    var s = ""
    for u in code.uppercased().unicodeScalars where u.value >= 65 && u.value <= 90 {
        if let sc = Unicode.Scalar(base + u.value - 65) { s.unicodeScalars.append(sc) }
    }
    return s
}

