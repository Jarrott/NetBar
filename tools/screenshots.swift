// 生成 README 用的截图（使用示例数据，不访问网络、不暴露真实 IP）
// 用法：tools/screenshots.sh   →  输出到 docs/
import Cocoa
import SwiftUI

@main
struct Screenshots {
    @MainActor
    static func main() {
        let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs"
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

        let model = sampleModel()
        for scheme in [ColorScheme.dark, .light] {
            let name = scheme == .dark ? "dark" : "light"
            save(Hero(model: model).environment(\.colorScheme, scheme), to: "\(out)/screenshot-\(name).png")
        }
        save(BadgeStrip(), to: "\(out)/badges.png")

        let blocked = blockedModel()
        for scheme in [ColorScheme.dark, .light] {
            let name = scheme == .dark ? "dark" : "light"
            save(Hero(model: blocked, height: 812).environment(\.colorScheme, scheme),
                 to: "\(out)/killswitch-\(name).png")
        }

        // 应用内升级：发现新版本时的卡片 + 展开的设置子菜单（显示当前版本号）
        let update = sampleModel()
        let v = Updater.currentVersion.split(separator: ".").compactMap { Int($0) }
        update.updateVersion = v.count >= 2 ? "\(v[0]).\(v[1] + 1).0" : "9.9.0"   // 示例：下一个小版本
        for scheme in [ColorScheme.dark, .light] {
            let name = scheme == .dark ? "dark" : "light"
            save(Hero(model: update, height: 730, showSettings: true).environment(\.colorScheme, scheme),
                 to: "\(out)/update-\(name).png")
        }
        // WebRTC：展开的 WebRTC 子菜单
        for scheme in [ColorScheme.dark, .light] {
            let name = scheme == .dark ? "dark" : "light"
            save(Hero(model: model, height: 652, showWebRTC: true).environment(\.colorScheme, scheme),
                 to: "\(out)/webrtc-\(name).png")
        }
        // IP 详情：纯净度、线路追踪两个标签页并排
        let (purity, route) = sampleDetail(model)
        for scheme in [ColorScheme.dark, .light] {
            let name = scheme == .dark ? "dark" : "light"
            save(DetailHero(model: model, purity: purity, route: route).environment(\.colorScheme, scheme),
                 to: "\(out)/detail-\(name).png")
        }

        // 只供检查用：其他防护状态的卡片
        if let review = ProcessInfo.processInfo.environment["NETBAR_REVIEW"] {
            let a = sampleModel(); a.helperInstalled = false
            save(CardView(model: a, onCopy: { _ in }).background(Color(white: 0.96)), to: "\(review)/not-installed.png")
            let b = sampleModel(); b.guardEnabled = false
            save(CardView(model: b, onCopy: { _ in }).background(Color(white: 0.17)).environment(\.colorScheme, .dark),
                 to: "\(review)/disabled.png")
            let c = sampleModel(); c.updateVersion = "1.2.0"
            save(CardView(model: c, onCopy: { _ in }).background(Color(white: 0.96)), to: "\(review)/update.png")
            let e = sampleModel(); e.webrtcMode = .allow; e.webrtcCheck = .leaks("198.51.100.200")
            save(CardView(model: e, onCopy: { _ in }).background(Color(white: 0.96)), to: "\(review)/webrtc-leak.png")
            let f = sampleModel(); f.webrtcMode = .block; f.webrtcCheck = .hidden
            save(CardView(model: f, onCopy: { _ in }).background(Color(white: 0.17)).environment(\.colorScheme, .dark),
                 to: "\(review)/webrtc-block.png")
            let g = sampleModel(); g.current?.locationCorrected = true; g.current?.locationNote = "ip-api 美国 · ipwho.is 韩国 · ip.guide 韩国"
            save(CardView(model: g, onCopy: { _ in }).background(Color(white: 0.96)), to: "\(review)/loc-corrected.png")
            let h = sampleModel(); h.current?.locationDisputed = true; h.current?.locationNote = "ip-api 美国 · ipwho.is 韩国 · ip.guide 日本"
            save(CardView(model: h, onCopy: { _ in }).background(Color(white: 0.17)).environment(\.colorScheme, .dark),
                 to: "\(review)/loc-disputed.png")
            let t = sampleModel(); t.current?.kind = .hosting
            t.trustedASNs = Set([t.current?.asn].compactMap { $0 }.compactMap { NetworkCheck.asnNumber($0) }.map(String.init))
            save(CardView(model: t, onCopy: { _ in }).background(Color(white: 0.17)).environment(\.colorScheme, .dark),
                 to: "\(review)/trusted.png")
            let pn = blockedModel(); pn.probeNote = "出口还是 198.51.100.7，节点没有切换成功，已重新断网（放行 0.3 秒）。"
            save(CardView(model: pn, onCopy: { _ in }).background(Color(white: 0.17)).environment(\.colorScheme, .dark),
                 to: "\(review)/probe-note.png")
            let an = blockedModel(); an.nextAutoProbe = Date().addingTimeInterval(120)
            an.probeNote = "自动检测 17:31：出口还是 198.51.100.7，节点没有切换成功，已重新断网（放行 0.3 秒）。"
            save(CardView(model: an, onCopy: { _ in }).background(Color(white: 0.96)), to: "\(review)/auto-probe.png")
            let pp = blockedModel(); pp.probing = true
            save(CardView(model: pp, onCopy: { _ in }).background(Color(white: 0.96)), to: "\(review)/probing.png")
            let d = sampleModel(); d.updateVersion = "1.2.0"; d.updating = true
            save(CardView(model: d, onCopy: { _ in }).background(Color(white: 0.17)).environment(\.colorScheme, .dark),
                 to: "\(review)/updating.png")
        }
        print("screenshots written to \(out)")
    }

    @MainActor
    static func sampleModel() -> Model {
        func info(_ ip: String, _ country: String, _ code: String, _ region: String, _ city: String,
                  _ isp: String, _ asn: String, _ kind: NetKind) -> IPInfo {
            IPInfo(ip: ip, country: country, countryCode: code, region: region, city: city,
                   isp: isp, org: isp, asn: asn, kind: kind, isProxy: false, source: "ip-api.com")
        }
        let cal = Calendar.current
        let base = cal.date(bySettingHour: 17, minute: 30, second: 12, of: Date())!
        let kr = info("203.0.113.42", "韩国", "KR", "首尔特别市", "首尔", "Example Broadband",
                      "AS64500 Example Broadband", .residential)
        let jp = info("198.51.100.7", "日本", "JP", "东京都", "东京", "Example Cloud", "AS64501 Example Cloud", .hosting)
        let us = info("192.0.2.88", "美国", "US", "加利福尼亚州", "洛杉矶", "Example Mobile", "AS64502 Example Mobile", .mobile)

        let m = Model()
        m.current = kr
        m.latencyMs = 186
        m.lastUpdate = base
        m.interfaceDesc = "Wi-Fi + VPN/其他（en0, utun4）"
        m.localAddresses = [LocalAddress(iface: "en0", address: "192.168.1.23", isIPv6: false)]
        m.helperInstalled = true
        m.guardEnabled = true
        m.guardSummary = "机房 IP · 中国大陆、朝鲜、缅甸"
        m.webrtcMode = .bind
        m.webrtcCheck = .matches(kr.ip)
        m.history = [
            HistoryEntry(date: base.addingTimeInterval(-60 * 3), info: kr),
            HistoryEntry(date: base.addingTimeInterval(-60 * 41), info: jp),
            HistoryEntry(date: base.addingTimeInterval(-60 * 95), info: us),
        ]
        return m
    }

    /// 示例详情（文档保留 IP 段，网络名称只是示意）
    @MainActor
    static func sampleDetail(_ m: Model) -> (DetailStore, DetailStore) {
        let ip = m.current!.ip
        let d = IPDetail(
            ip: ip, score: 95,
            flags: [RiskFlag(name: "机房 IP", okName: "非机房", hit: false),
                    RiskFlag(name: "代理标记", okName: "无代理标记", hit: false),
                    RiskFlag(name: "VPN", okName: "非 VPN", hit: false),
                    RiskFlag(name: "广播 IP", okName: "原生 IP", hit: false),
                    RiskFlag(name: "高风险", okName: "低风险", hit: false)],
            deductions: [Deduction(reason: "proxycheck.io 风险值 17", points: 5)],
            networkType: "住宅宽带", risk: 17, devices: 3, cidr: "203.0.113.0/24", rir: "APNIC",
            asnCountry: "KR", geoCountry: "KR", native: true, reverse: nil, timezone: "Asia/Seoul",
            sources: ["ip-api.com", "proxycheck.io", "ip2location.io", "ip.guide"], failed: [])
        let hops: [Hop] = [
            Hop(ttl: 1, ip: "192.168.1.1", rtt: 1.2), Hop(ttl: 2, ip: "100.64.12.1", rtt: 3.4),
            Hop(ttl: 3, ip: "100.64.80.9", rtt: 4.1), Hop(ttl: 4, ip: "198.51.100.21", rtt: 6.8),
            Hop(ttl: 5, ip: "198.51.100.66", rtt: 27.5), Hop(ttl: 6, ip: nil, rtt: nil),
            Hop(ttl: 7, ip: "192.0.2.14", rtt: 58.2), Hop(ttl: 8, ip: "192.0.2.77", rtt: 61.0),
            Hop(ttl: 9, ip: "203.0.113.1", rtt: 72.4), Hop(ttl: 10, ip: ip, rtt: 73.9),
        ]
        let info: [String: HopInfo] = [
            "198.51.100.21": HopInfo(country: "中国", countryCode: "CN", city: "上海", isp: "", asNumber: 4809, asName: "CHINATELECOM-CORE-WAN-CN2"),
            "198.51.100.66": HopInfo(country: "中国", countryCode: "CN", city: "上海", isp: "", asNumber: 4809, asName: "CHINATELECOM-CORE-WAN-CN2"),
            "192.0.2.14": HopInfo(country: "日本", countryCode: "JP", city: "东京", isp: "", asNumber: 2914, asName: "NTT-DATA-2914"),
            "192.0.2.77": HopInfo(country: "日本", countryCode: "JP", city: "东京", isp: "", asNumber: 2914, asName: "NTT-DATA-2914"),
            "203.0.113.1": HopInfo(country: "韩国", countryCode: "KR", city: "首尔", isp: "Example Broadband", asNumber: 64500, asName: "EXAMPLE"),
            ip: HopInfo(country: "韩国", countryCode: "KR", city: "首尔", isp: "Example Broadband", asNumber: 64500, asName: "EXAMPLE"),
        ]
        func store(_ tab: DetailStore.Tab) -> DetailStore {
            let s = DetailStore()
            s.ip = ip; s.detail = d; s.hops = hops; s.hopInfo = info; s.traceFinished = true; s.tab = tab
            return s
        }
        return (store(.purity), store(.route))
    }

    @MainActor
    static func blockedModel() -> Model {
        let m = sampleModel()
        let jp = m.history[1].info
        m.current = jp
        m.history.insert(HistoryEntry(date: m.lastUpdate!.addingTimeInterval(-2), info: jp), at: 0)
        m.history = Array(m.history.prefix(3))
        m.blocked = true
        m.blockReason = "机房 IP（\(jp.isp)）"
        m.blockedIP = jp.ip
        m.blockedAt = m.lastUpdate
        m.nextAutoProbe = m.lastUpdate?.addingTimeInterval(60)
        m.helperInstalled = true
        return m
    }

    @MainActor
    static func save<V: View>(_ view: V, to path: String) {
        let r = ImageRenderer(content: view)
        r.scale = 2
        guard let img = r.nsImage, let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            print("render failed: \(path)"); return
        }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - 模拟桌面 + 菜单栏 + 下拉菜单

private struct Hero: View {
    @ObservedObject var model: Model
    var height: CGFloat = 614
    var showSettings = false
    var showWebRTC = false
    @Environment(\.colorScheme) var scheme
    var dark: Bool { scheme == .dark }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: dark
                    ? [Color(red: 0.10, green: 0.12, blue: 0.28), Color(red: 0.05, green: 0.30, blue: 0.42)]
                    : [Color(red: 0.62, green: 0.78, blue: 0.98), Color(red: 0.80, green: 0.93, blue: 0.92)],
                startPoint: .topLeading, endPoint: .bottomTrailing)

            VStack(spacing: 0) {
                MenuBar(model: model)
                HStack {
                    Spacer()
                    Dropdown(model: model, settingsOpen: showSettings, webrtcOpen: showWebRTC)
                        .padding(.trailing, showWebRTC ? 24 : (showSettings ? 40 : 120))
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
        }
        .frame(width: 760, height: height)
    }
}

private struct MenuBar: View {
    @ObservedObject var model: Model
    @Environment(\.colorScheme) var scheme

    var body: some View {
        let fg: Color = scheme == .dark ? .white : .black
        HStack(spacing: 16) {
            Image(systemName: "apple.logo").font(.system(size: 14))
            Text("访达").fontWeight(.bold)
            Text("文件")
            Text("编辑")
            Text("显示")
            Spacer()
            HStack(spacing: 4) {
                Text(model.current?.country ?? "")
                if model.blocked {
                    Image(nsImage: StatusBadge.image(text: "已断网", color: .systemRed))
                } else if let k = model.current?.kind {
                    Image(nsImage: StatusBadge.image(text: k.rawValue, color: k.color))
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(fg.opacity(0.18)))
            Image(systemName: "wifi")
            Image(systemName: "battery.100")
            Text("12月4日 周五 17:30")
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(fg)
        .padding(.horizontal, 14)
        .frame(height: 26)
        .background(scheme == .dark ? Color.black.opacity(0.35) : Color.white.opacity(0.55))
    }
}

private struct Dropdown: View {
    @ObservedObject var model: Model
    var settingsOpen = false
    var webrtcOpen = false
    static let submenuDrop: CGFloat = 60
    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardView(model: model, onCopy: { _ in }, onShowDetail: {})
            divider
            if let v = model.updateVersion { row("arrow.down.circle", "升级到 \(v)") }
            if model.blocked { row("checkmark.shield", "检测并恢复网络") }
            row("arrow.clockwise", "立即刷新", key: "R")
            row("doc.on.doc", "复制出口 IP", key: "C")
            row(model.webrtcMode.symbol, "WebRTC：\(model.webrtcMode.title)", submenu: true, highlighted: webrtcOpen)
                // 靠近屏幕底部时 macOS 会把子菜单整体上移，这里同样上移
                .overlay(alignment: .bottomLeading) {
                    if webrtcOpen {
                        WebRTCMenu(model: model).fixedSize().offset(x: -358, y: 112)
                    }
                }
            divider
            row("gearshape", "设置", submenu: true, highlighted: settingsOpen)
                // 展开的子菜单开在左侧；靠近屏幕底部时 macOS 会把子菜单整体上移，这里同样上移
                .overlay(alignment: .bottomLeading) {
                    if settingsOpen {
                        SettingsMenu().fixedSize().offset(x: -198, y: Self.submenuDrop)
                    }
                }
            row("arrow.triangle.2.circlepath", "检查更新…")
            row("power", "退出 NetBar", key: "Q")
        }
        .padding(.bottom, 6)
        .frame(width: 310)
        .background(
            RoundedRectangle(cornerRadius: 13)
                .fill(scheme == .dark ? Color(white: 0.17) : Color(white: 0.97))
                .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        )
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.12)))
    }

    private var divider: some View { Divider().padding(.vertical, 5).padding(.horizontal, 14) }

    /// 和真实菜单一致：左侧图标，快捷键用浅色分开显示，子菜单用粗箭头
    private func row(_ symbol: String, _ title: String, key: String? = nil, submenu: Bool = false,
                     highlighted: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).frame(width: 16)
            Text(title)
            Spacer()
            if let key {
                HStack(spacing: 3) { Text("⌘"); Text(key) }
                    .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
            }
            if submenu {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color.accentColor : .clear))
        .padding(.horizontal, 6)
    }
}

/// 展开的「设置」子菜单（和 main.swift 里 rebuildSettings 的内容一致）
private struct SettingsMenu: View {
    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("刷新间隔")
            check("10 秒", false, indent: true)
            check("30 秒", true, indent: true)
            check("1 分钟", false, indent: true)
            check("5 分钟", false, indent: true)
            check("快速检测出口变化", true)
            divider
            header("菜单栏显示")
            check("国旗", true, indent: true)
            check("城市", false, indent: true)
            check("IP 地址", false, indent: true)
            divider
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled").frame(width: 14)
                Text("安全防护")
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
            }
            .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 3)
            divider
            check("IP 变化时通知", false)
            check("开机启动", true)
            check("自动检查更新", true)
            divider
            header("NetBar \(Updater.currentVersion)")
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
        .frame(width: 200)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(scheme == .dark ? Color(white: 0.19) : Color(white: 0.98))
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
    }

    private var divider: some View { Divider().padding(.vertical, 5).padding(.horizontal, 10) }

    private func header(_ t: String) -> some View {
        Text(t).foregroundStyle(.secondary)
            .padding(.leading, 34).padding(.vertical, 3)
    }

    private func check(_ t: String, _ on: Bool, indent: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                .frame(width: 14).opacity(on ? 1 : 0)
            Text(t)
        }
        .padding(.leading, indent ? 32 : 12).padding(.vertical, 3)
    }
}

/// 展开的「WebRTC」子菜单（和 main.swift 里 rebuildWebRTCMenu 的内容一致）
private struct WebRTCMenu: View {
    @ObservedObject var model: Model
    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(status).foregroundStyle(.secondary).lineLimit(1)
                .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 3)
            divider
            ForEach(WebRTCMode.allCases, id: \.self) { m in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 14).opacity(m == model.webrtcMode ? 1 : 0)
                    Image(systemName: m.symbol).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.title)
                        Text(m.explanation).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 3.5)
            }
            divider
            HStack(spacing: 6) {
                Color.clear.frame(width: 14, height: 1)
                Image(systemName: "arrow.clockwise").frame(width: 18)
                Text("重新检测")
            }
            .padding(.leading, 12).padding(.vertical, 3)
        }
        .font(.system(size: 13))
        .padding(.vertical, 6)
        .frame(width: 350, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9)
                .fill(scheme == .dark ? Color(white: 0.19) : Color(white: 0.98))
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
    }

    private var status: String {
        if case .matches(let ip) = model.webrtcCheck { return "网页通过 WebRTC 看到 \(ip)，与出口一致" }
        return "网页通过 WebRTC 拿不到公网 IP"
    }

    private var divider: some View { Divider().padding(.vertical, 5).padding(.horizontal, 10) }
}

/// 菜单栏 + 两个并排的详情面板
private struct DetailHero: View {
    @ObservedObject var model: Model
    let purity: DetailStore
    let route: DetailStore
    @Environment(\.colorScheme) var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack(alignment: .top) {
            LinearGradient(
                colors: dark
                    ? [Color(red: 0.10, green: 0.12, blue: 0.28), Color(red: 0.05, green: 0.30, blue: 0.42)]
                    : [Color(red: 0.62, green: 0.78, blue: 0.98), Color(red: 0.80, green: 0.93, blue: 0.92)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 0) {
                MenuBar(model: model)
                HStack(alignment: .top, spacing: 30) {
                    panel(DetailPage(model: model, detail: purity, onBack: {}))
                    panel(DetailPage(model: model, detail: route, onBack: {}))
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
        }
        .frame(width: 760, height: 552)
    }

    private func panel<V: View>(_ v: V) -> some View {
        v.padding(.bottom, 6)
            .background(
                RoundedRectangle(cornerRadius: 13)
                    .fill(scheme == .dark ? Color(white: 0.17) : Color(white: 0.97))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.12)))
    }
}

// MARK: - 四种类型徽章

private struct BadgeStrip: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach([("light", ColorScheme.light), ("dark", ColorScheme.dark)], id: \.0) { _, scheme in
                HStack(spacing: 18) {
                    item("韩国", .residential)
                    item("美国", .mobile)
                    item("日本", .hosting)
                    item("新加坡", .unknown)
                }
                .padding(.horizontal, 16)
                .frame(height: 30)
                .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.93))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .environment(\.colorScheme, scheme)
            }
        }
        .padding(10)
    }

    private func item(_ country: String, _ kind: NetKind) -> some View {
        HStack(spacing: 4) {
            Text(country).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
            Image(nsImage: StatusBadge.image(text: kind.rawValue, color: kind.color))
        }
    }
}
