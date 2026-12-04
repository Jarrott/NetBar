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

    // 机房/云厂商关键字，用于兜底判断（主接口的 hosting 字段漏判时也会补上）
    static let hostingKeywords = [
        "hosting", "cloud", "data center", "datacenter", "server", "vps", "colocation",
        "amazon", "aws", "google cloud", "microsoft", "azure", "oracle", "alibaba", "aliyun",
        "tencent", "huawei", "digitalocean", "linode", "akamai", "vultr", "choopa", "ovh",
        "hetzner", "contabo", "leaseweb", "m247", "cogent", "zenlayer", "dmit", "bandwagon",
        "it7", "racknerd", "colocrossing", "cloudflare", "fastly", "gcore", "kamatera",
        "scaleway", "upcloud", "hostinger", "psychz", "quadranet", "multacom", "datacamp",
    ]

    static func guessHosting(_ texts: [String]) -> Bool {
        let s = texts.joined(separator: " ").lowercased()
        return hostingKeywords.contains { s.contains($0) }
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
        let (data, _) = try await session.data(from: url)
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
        if mobile { kind = .mobile }
        else if hosting || guessHosting([isp, org, asn]) { kind = .hosting }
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
            source: "ip-api.com"
        )
    }

    /// 备用接口 ipwho.is（HTTPS，没有线路类型字段，只能按 ISP 名称推断）
    static func ipWhoIs() async throws -> IPInfo {
        let url = URL(string: "https://ipwho.is/?lang=zh-CN")!
        let (data, _) = try await session.data(from: url)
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
            kind: guessHosting([isp, org, conn["domain"] as? String ?? ""]) ? .hosting : .unknown,
            isProxy: false,
            source: "ipwho.is"
        )
    }

    static func fetch() async throws -> IPInfo {
        do { return try await ipAPI() }
        catch { return try await ipWhoIs() }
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

