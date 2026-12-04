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
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.symbol).font(.system(size: 10, weight: .bold))
            Text(kind.rawValue).font(.system(size: 12, weight: .bold))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.online {
                StatusBlock(symbol: "wifi.slash", title: "网络未连接", detail: "恢复连接后会自动检测")
            } else if let c = model.current {
                Header(info: c, refreshing: model.refreshing)
                IPRow(ip: c.ip, onCopy: onCopy)
                if let e = model.lastError {
                    Label("最近一次检测失败：\(e)", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                Details(info: c, model: model)
            } else if let e = model.lastError {
                StatusBlock(symbol: "exclamationmark.triangle", title: "无法获取出口信息", detail: e)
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
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                KindBadge(kind: info.kind)
                if info.isProxy {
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

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            if !info.isp.isEmpty { row("building.2", "运营商", info.isp) }
            if !info.org.isEmpty && info.org != info.isp { row("person.2", "组织", info.org) }
            if !info.asn.isEmpty { row("number", "ASN", info.asn) }
            row("network", "接口", model.interfaceDesc)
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
    private func icon(_ s: String) -> some View {
        Image(systemName: s).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 16)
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
