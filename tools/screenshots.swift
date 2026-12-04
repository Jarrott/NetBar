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
            save(Hero(model: blocked, height: 714).environment(\.colorScheme, scheme),
                 to: "\(out)/killswitch-\(name).png")
        }

        // 应用内升级：发现新版本时的卡片 + 展开的设置子菜单（显示当前版本号）
        let update = sampleModel()
        update.updateVersion = "1.3.0"
        for scheme in [ColorScheme.dark, .light] {
            let name = scheme == .dark ? "dark" : "light"
            save(Hero(model: update, height: 664, showSettings: true).environment(\.colorScheme, scheme),
                 to: "\(out)/update-\(name).png")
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
        m.history = [
            HistoryEntry(date: base.addingTimeInterval(-60 * 3), info: kr),
            HistoryEntry(date: base.addingTimeInterval(-60 * 41), info: jp),
            HistoryEntry(date: base.addingTimeInterval(-60 * 95), info: us),
        ]
        return m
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
    var height: CGFloat = 550
    var showSettings = false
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
                    Dropdown(model: model, settingsOpen: showSettings)
                        .padding(.trailing, showSettings ? 40 : 120)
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
    static let submenuDrop: CGFloat = 60
    @Environment(\.colorScheme) var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardView(model: model, onCopy: { _ in })
            divider
            if let v = model.updateVersion { row("arrow.down.circle", "升级到 \(v)") }
            if model.blocked { row("checkmark.shield", "恢复放行网络") }
            row("arrow.clockwise", "立即刷新", key: "R")
            row("doc.on.doc", "复制出口 IP", key: "C")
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
