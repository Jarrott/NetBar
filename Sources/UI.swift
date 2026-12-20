// 界面：菜单栏徽章 + 下拉信息卡片
import Cocoa
import SwiftUI

// MARK: - 共享状态

@MainActor
final class Model: ObservableObject {
    @Published var current: IPInfo?
    @Published var lastError: String?
    @Published var lastUpdate: Date?
    @Published var latencyMs: Int?
    @Published var history: [HistoryEntry] = []
    @Published var refreshing = false
    @Published var online = true
    @Published var interfaceDesc = "—"
    @Published var localAddresses: [LocalAddress] = []

    // 安全防护
    @Published var helperInstalled = false
    @Published var guardEnabled = true
    @Published var guardSummary = ""
    /// 可信出口的 ASN 编号
    @Published var trustedASNs: Set<String> = []

    // 应用内升级
    @Published var updateVersion: String?
    @Published var updatePage: URL?
    @Published var updating = false
    @Published var updateError: String?
    @Published var blocked = false
    @Published var blockReason: String?
    @Published var blockedAt: Date?
    @Published var blockedIP: String?
    /// 断网期间短暂放行、检测当前出口
    @Published var probing = false
    /// 上一次「检测并恢复」的结果，例如「出口仍是 x，已重新断网」
    @Published var probeNote: String?
    /// 下一次自动检测的时间（自动断网且开启了自动恢复时）
    @Published var nextAutoProbe: Date?
    @Published var guardWarning: String?
    @Published var allowedReason: String?

    // WebRTC
    @Published var webrtcMode: WebRTCMode = WebRTC.mode
    @Published var webrtcCheck: WebRTCCheck?
}

// MARK: - 菜单栏徽章

enum StatusBadge {
    /// 圆角彩色小标签，例如绿色底白字的「家宽」
    static func image(text: String, color: NSColor) -> NSImage {
        let font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let ts = (text as NSString).size(withAttributes: attrs)
        let h: CGFloat = 15
        let w = ceil(ts.width) + 10
        let img = NSImage(size: NSSize(width: w, height: h), flipped: false) { r in
            color.setFill()
            NSBezierPath(roundedRect: r, xRadius: 4.5, yRadius: 4.5).fill()
            (text as NSString).draw(at: NSPoint(x: 5, y: (h - ts.height) / 2 + 0.5), withAttributes: attrs)
            return true
        }
        img.isTemplate = false
        return img
    }

    /// 可信出口：用一个绿色圆点代替类型标签
    static func dot(color: NSColor = .systemGreen) -> NSImage {
        let d: CGFloat = 8
        let img = NSImage(size: NSSize(width: d + 2, height: 15), flipped: false) { r in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1, y: (r.height - d) / 2, width: d, height: d)).fill()
            return true
        }
        img.isTemplate = false
        return img
    }

    static func symbol(_ name: String) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        img?.isTemplate = true
        return img
    }
}

// MARK: - 下拉卡片

enum Fmt {
    static let hm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
    static let hms: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
}

struct KindBadge: View {
    let kind: NetKind
    /// 末尾带一个小箭头，提示可以点开详情
    var showsMore = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.symbol).font(.system(size: 10, weight: .bold))
            Text(kind.rawValue).font(.system(size: 12, weight: .bold))
            if showsMore {
                Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .heavy)).opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color(nsColor: kind.color)))
    }
}

struct CardView: View {
    @ObservedObject var model: Model
    var onCopy: (String) -> Void
    var onRestore: () -> Void = {}
    /// 断网时：短暂放行检测当前出口，安全才恢复
    var onProbe: () -> Void = {}
    /// 断网时：把这个出口加进可信列表并恢复
    var onAllowExit: () -> Void = {}
    var onInstall: () -> Void = {}
    var onUpdate: () -> Void = {}
    var onOpenRelease: () -> Void = {}
    /// 点类型标签翻到 IP 详情；为 nil 时标签不可点
    var onShowDetail: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.updateVersion != nil {
                UpdateBanner(model: model, onUpdate: onUpdate, onOpenRelease: onOpenRelease)
            }
            if model.blocked {
                BlockedBanner(model: model, onRestore: onRestore, onProbe: onProbe, onAllowExit: onAllowExit)
            } else if let w = model.guardWarning {
                WarningBanner(text: w, showInstall: !model.helperInstalled, onInstall: onInstall)
            } else if let a = model.allowedReason {
                Label(a, systemImage: "checkmark.shield")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.online {
                StatusBlock(symbol: "wifi.slash", title: "网络未连接", detail: "恢复连接后会自动检测")
            } else if let c = model.current {
                Header(info: c, refreshing: model.refreshing,
                       trusted: NetworkCheck.asnNumber(c.asn).map { model.trustedASNs.contains(String($0)) } ?? false,
                       onTapKind: onShowDetail)
                IPRow(ip: c.ip, onCopy: onCopy)
                if let e = model.lastError {
                    Label("最近一次检测失败：\(e)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                Details(info: c, model: model, onCopy: onCopy)
                ProtectionTiles(model: model, onInstall: onInstall)
            } else if let e = model.lastError {
                StatusBlock(symbol: "exclamationmark.triangle", title: "无法获取出口信息", detail: e)
                LocalList(addresses: model.localAddresses, onCopy: onCopy)
                ProtectionTiles(model: model, onInstall: onInstall)
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在检测出口…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            }

            if model.history.count > 1 {
                HistoryList(history: Array(model.history.prefix(5)), onCopy: onCopy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .frame(width: 310, alignment: .leading)
    }
}

private struct StatusBlock: View {
    let symbol: String, title: String, detail: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
    }
}

private struct Header: View {
    let info: IPInfo
    let refreshing: Bool
    var trusted = false
    var onTapKind: (() -> Void)? = nil

    private var subtitle: String {
        var parts: [String] = []
        for p in [info.region, info.city] where !p.isEmpty && p != info.country && !parts.contains(p) {
            parts.append(p)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(flagEmoji(info.countryCode).isEmpty ? "🌐" : flagEmoji(info.countryCode))
                .font(.system(size: 34))
            VStack(alignment: .leading, spacing: 2) {
                Text(info.country).font(.system(size: 17, weight: .semibold))
                if !subtitle.isEmpty || info.locationNote != nil {
                    HStack(spacing: 5) {
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if info.locationDisputed {
                            LocationTag(text: "位置存疑", color: .orange, note: info.locationNote)
                        } else if info.locationCorrected {
                            LocationTag(text: "已校正", color: .secondary, note: info.locationNote)
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if let onTapKind {
                    Button(action: onTapKind) { KindBadge(kind: info.kind, showsMore: true) }
                        .buttonStyle(.plain)
                        .help((info.kindReason.map { "判断依据：\($0)\n" } ?? "") + "点击查看 IP 详情：纯净度、线路追踪")
                } else {
                    KindBadge(kind: info.kind)
                }
                if trusted {
                    HStack(spacing: 3) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text("可信出口")
                    }
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("你已信任这个出口网络，不会因为线路类型而断网")
                } else if info.isProxy {
                    Text("已标记为代理")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.orange)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if refreshing {
                ProgressView().controlSize(.mini).offset(x: 6, y: -6)
            }
        }
    }
}

/// 位置来源有分歧时的小标签，鼠标停留显示各数据源的判断
private struct LocationTag: View {
    let text: String
    let color: Color
    let note: String?

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().strokeBorder(color.opacity(0.5), lineWidth: 0.8))
            .fixedSize()
            .help(helpText)
    }

    private var helpText: String {
        let detail = note.map { "各数据源：\($0)" } ?? ""
        return text == "位置存疑"
            ? "几个数据源对这个 IP 在哪个国家说法不一，没有多数结论。\(detail)"
            : "主数据源的位置和其他数据源不一致，已按多数数据源校正。\(detail)"
    }
}

private struct IPRow: View {
    let ip: String
    var onCopy: (String) -> Void
    @State private var copied = false

    var body: some View {
        HStack {
            Text(ip)
                .font(.system(size: 15, weight: .medium, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer()
            Button {
                onCopy(ip)
                withAnimation(.easeOut(duration: 0.15)) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    withAnimation { copied = false }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    Text(copied ? "已复制" : "复制")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(copied ? Color.green : Color.accentColor)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
    }
}

private struct Details: View {
    let info: IPInfo
    @ObservedObject var model: Model
    var onCopy: (String) -> Void

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            if !info.isp.isEmpty { row("building.2", "运营商", info.isp) }
            if !info.org.isEmpty && info.org != info.isp { row("person.2", "组织", info.org) }
            if !info.asn.isEmpty { row("number", "ASN", info.asn) }
            row("network", "接口", model.interfaceDesc)
            ForEach(Array(model.localAddresses.enumerated()), id: \.element.id) { i, a in
                GridRow {
                    icon(i == 0 ? "house" : "")
                    label(i == 0 ? "内网" : "")
                    LocalValue(address: a, onCopy: onCopy)
                }
            }
            if let ms = model.latencyMs {
                GridRow {
                    icon("gauge.with.needle")
                    label("耗时")
                    HStack(spacing: 5) {
                        Circle().fill(latencyColor(ms)).frame(width: 7, height: 7)
                        Text("\(ms) ms").monospacedDigit()
                    }
                    .font(.system(size: 12))
                }
            }
            if let d = model.lastUpdate {
                row("clock", "更新", "\(Fmt.hms.string(from: d)) · \(info.source)")
            }
        }
    }

    private func latencyColor(_ ms: Int) -> Color {
        ms < 400 ? .green : (ms < 1000 ? .orange : .red)
    }
    @ViewBuilder
    private func icon(_ s: String) -> some View {
        if s.isEmpty {
            Color.clear.frame(width: 16, height: 1)
        } else {
            Image(systemName: s).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
        }
    }
    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(.secondary)
    }
    private func row(_ sym: String, _ k: String, _ v: String) -> some View {
        GridRow {
            icon(sym)
            label(k)
            Text(v).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
        }
    }
}

private struct HistoryList: View {
    let history: [HistoryEntry]
    var onCopy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("最近变化").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(history) { h in
                HStack(spacing: 6) {
                    Text(Fmt.hm.string(from: h.date))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .leading)
                    Circle().fill(Color(nsColor: h.info.kind.color)).frame(width: 6, height: 6)
                    Text("\(flagEmoji(h.info.countryCode)) \(h.info.country)-\(h.info.kind.rawValue)")
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(h.info.ip)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 11))
                .contentShape(Rectangle())
                .onTapGesture { onCopy(h.info.ip) }
                .help("点击复制 IP")
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - 内网 IP

private struct LocalValue: View {
    let address: LocalAddress
    var onCopy: (String) -> Void
    var body: some View {
        HStack(spacing: 4) {
            Text(address.address)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(address.iface).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { onCopy(address.address) }
        .help("点击复制")
    }
}

private struct LocalList: View {
    let addresses: [LocalAddress]
    var onCopy: (String) -> Void
    var body: some View {
        if !addresses.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("内网 IP").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                ForEach(addresses) { LocalValue(address: $0, onCopy: onCopy) }
            }
        }
    }
}

// MARK: - 安全防护横幅

private struct BlockedBanner: View {
    @ObservedObject var model: Model
    /// 不检测，直接放行（包括被拦截的这个出口）
    var onRestore: () -> Void
    var onProbe: () -> Void
    var onAllowExit: () -> Void = {}

    /// 当前出口就是被断网的那个，并且能拿到它的网络（ASN）
    private var canTrust: Bool {
        guard !model.probing, let c = model.current, c.ip == model.blockedIP else { return false }
        return NetworkCheck.asnNumber(c.asn) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "xmark.shield.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 3) {
                    Text("已断开出口网络").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    if let r = model.blockReason {
                        Text(r).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let meta = [model.blockedIP, model.blockedAt.map { Fmt.hms.string(from: $0) }]
                        .compactMap { $0 }.joined(separator: " · ")
                    if !meta.isEmpty {
                        Text(meta).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            Button(action: onProbe) {
                HStack(spacing: 6) {
                    if model.probing {
                        Image(systemName: "hourglass")
                        Text("正在检测当前出口…")
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("检测并恢复")
                    }
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemRed))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 7).fill(.white))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("短暂放行 1–3 秒，检测当前出口：安全就恢复网络，不安全或检测不到就立即重新断网")
            if let note = model.probeNote, !model.probing {
                Label(note, systemImage: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if canTrust {
                Button(action: onAllowExit) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle")
                        Text("信任这个出口网络并恢复")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.8), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("把这个出口所在的网络（ASN）加进「可信出口」，以后不再因为它断网。可在「设置 → 安全防护」里移除")
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(model.nextAutoProbe.map { "\(Fmt.hms.string(from: $0)) 自动检测，出口安全就自动恢复。" }
                     ?? "切换节点后点「检测并恢复」，确认安全才恢复网络。")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: onRestore) {
                    Text("强制恢复").underline()
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .buttonStyle(.plain)
                .disabled(model.probing)
                .help("不检测，直接恢复网络，被拦截的这个出口也会放行，直到出口 IP 变化")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .systemRed)))
    }
}

private struct WarningBanner: View {
    let text: String
    let showInstall: Bool
    var onInstall: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.shield.fill")
                .font(.system(size: 11.5, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            if showInstall {
                Button(action: onInstall) {
                    Text("安装断网组件…")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.orange.opacity(0.2)))
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Color.orange)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.orange.opacity(0.12)))
    }
}

// MARK: - 防护状态

/// 「断网防护」和「WebRTC」两块并排的状态卡：状态一眼能看清，下面一行是说明
struct ProtectionTiles: View {
    @ObservedObject var model: Model
    var onInstall: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            StatusTile(symbol: "shield.lefthalf.filled", title: "断网防护",
                       status: guardStatus, detail: guardDetail, tint: guardTint,
                       action: needsInstall ? ("安装", onInstall) : nil)
            StatusTile(symbol: model.webrtcMode.symbol, title: "WebRTC",
                       status: rtcStatus, detail: rtcDetail, tint: rtcTint, action: nil)
                .help(model.webrtcCheck?.isLeak == true
                      ? "网页通过 WebRTC 能看到另一个 IP。在菜单「WebRTC」里选「跟随出口 IP」可以拦截"
                      : "NetBar 用和浏览器相同的 STUN 请求，检测网页通过 WebRTC 能拿到的公网 IP。在菜单「WebRTC」里切换模式")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var needsInstall: Bool { !model.helperInstalled && model.guardEnabled && !model.blocked }

    private var guardStatus: String {
        if model.blocked { return "已断网" }
        if !model.guardEnabled { return "已关闭" }
        return model.helperInstalled ? "已就绪" : "未安装"
    }
    private var guardDetail: String {
        if model.blocked {
            return model.nextAutoProbe.map { "\(Fmt.hm.string(from: $0)) 自动检测恢复" } ?? "切换节点后点上方「检测并恢复」"
        }
        if !model.guardEnabled { return "危险出口时不会自动断网" }
        if !model.helperInstalled { return "安装组件后才能自动断网" }
        return model.guardSummary.isEmpty ? "未设置触发条件" : model.guardSummary
    }
    private var guardTint: Color {
        if model.blocked { return Color(nsColor: .systemRed) }
        if !model.guardEnabled { return .gray }
        return model.helperInstalled ? Color(nsColor: .systemGreen) : .orange
    }

    private var rtcStatus: String {
        if model.blocked { return "暂停检测" }
        switch model.webrtcCheck {
        case nil, .checking?: return "检测中…"
        case .matches?: return "无泄露"
        case .hidden?: return model.webrtcMode == .allow ? "无泄露" : "已拦截"
        case .leaks?: return "IP 不一致"
        }
    }
    private var rtcDetail: String {
        let mode = model.webrtcMode.title
        if model.blocked { return "\(mode) · 断网期间不会泄露" }
        switch model.webrtcCheck {
        case nil, .checking?: return mode
        case .matches?: return "\(mode) · 与出口一致"
        case .hidden?: return "\(mode) · 拿不到公网 IP"
        case .leaks(let ip)?: return "网页看到 \(ip)"
        }
    }
    private var rtcTint: Color {
        if model.blocked { return .gray }
        switch model.webrtcCheck {
        case nil, .checking?: return .gray
        case .leaks?: return .orange
        case .matches?, .hidden?: return Color(nsColor: .systemGreen)
        }
    }
}

private struct StatusTile: View {
    let symbol: String
    let title: String
    let status: String
    let detail: String
    let tint: Color
    let action: (String, () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(status).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                Spacer(minLength: 0)
                if let action {
                    Button(action: action.1) {
                        Text(action.0)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(tint.opacity(0.18)))
                            .foregroundStyle(tint)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.16)))
    }
}

// MARK: - 新版本横幅

private struct UpdateBanner: View {
    @ObservedObject var model: Model
    var onUpdate: () -> Void
    var onOpenRelease: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("发现新版本 \(model.updateVersion ?? "")").font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 4) {
                        Text("当前 \(Updater.currentVersion)").foregroundStyle(.secondary)
                        Text("·").foregroundStyle(.secondary)
                        Button("查看更新内容", action: onOpenRelease)
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                    }
                    .font(.system(size: 11))
                }
                Spacer(minLength: 4)
                if model.updating {
                    ProgressView().controlSize(.small)
                } else {
                    Button(action: onUpdate) {
                        Text("立即升级")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    .buttonStyle(.plain)
                }
            }
            if model.updating {
                Text("正在下载并校验，完成后会自动重启 NetBar…")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let e = model.updateError {
                Text(e).font(.system(size: 10.5)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.10)))
    }
}
