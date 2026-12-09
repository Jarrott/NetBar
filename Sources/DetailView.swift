// 卡片翻转容器 + IP 详情页
import Cocoa
import SwiftUI

// MARK: - 翻转容器

/// 正面是信息卡片，点类型标签翻到背面的 IP 详情
struct CardContainer: View {
    @ObservedObject var model: Model
    @ObservedObject var detail: DetailStore
    var onCopy: (String) -> Void
    var onRestore: () -> Void = {}
    var onProbe: () -> Void = {}
    var onAllowExit: () -> Void = {}
    var onInstall: () -> Void = {}
    var onUpdate: () -> Void = {}
    var onOpenRelease: () -> Void = {}
    /// 卡片尺寸变化后通知菜单重新排版
    var onLayout: () -> Void = {}

    @State private var angle: Double = 0
    @State private var frontMounted = true
    @State private var backMounted = false
    @State private var flipToken = 0

    var body: some View {
        ZStack(alignment: .top) {
            if frontMounted {
                CardView(model: model, onCopy: onCopy, onRestore: onRestore, onProbe: onProbe, onAllowExit: onAllowExit, onInstall: onInstall,
                         onUpdate: onUpdate, onOpenRelease: onOpenRelease,
                         onShowDetail: { detail.showing = true })
                    .modifier(FlipFace(angle: angle, isBack: false))
            }
            if backMounted {
                DetailPage(model: model, detail: detail, onBack: { detail.showing = false })
                    .modifier(FlipFace(angle: angle, isBack: true))
            }
        }
        .onChange(of: detail.showing) { showing in flip(to: showing) }
        .onChange(of: model.current?.ip) { _ in
            if detail.showing, let c = model.current { detail.prepare(for: c) }
        }
        .onChange(of: detail.hops.count) { _ in relayout() }
        .onChange(of: detail.hopInfo.count) { _ in relayout() }
        .onChange(of: detail.loading) { _ in relayout() }
        .onChange(of: detail.tab) { _ in relayout() }
        .onChange(of: detail.traceFinished) { _ in relayout() }
    }

    private func relayout() {
        DispatchQueue.main.async { onLayout() }
    }

    private func flip(to back: Bool) {
        flipToken += 1
        let token = flipToken
        if back, let c = model.current { detail.prepare(for: c) }
        guard detail.animateNextFlip else {
            detail.animateNextFlip = true
            angle = back ? 180 : 0
            frontMounted = !back
            backMounted = back
            relayout()
            return
        }
        // 翻转过程中两面都在，结束后只留下当前这一面，菜单随之调整高度
        frontMounted = true
        backMounted = true
        relayout()
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { angle = back ? 180 : 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard token == flipToken else { return }
            frontMounted = !back
            backMounted = back
            relayout()
        }
    }
}

/// 绕 Y 轴翻转；转过 90° 时切换显示的那一面
private struct FlipFace: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let visible = isBack ? angle >= 90 : angle < 90
        content
            .rotation3DEffect(.degrees(isBack ? angle - 180 : angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
    }
}

// MARK: - 详情页

struct DetailPage: View {
    @ObservedObject var model: Model
    @ObservedObject var detail: DetailStore
    var onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TopBar(info: model.current, busy: detail.loading || detail.tracing, onBack: onBack) {
                if let c = model.current { detail.reload(c) }
            }
            if model.blocked {
                Notice(symbol: "xmark.shield", text: "当前处于断网状态，恢复网络后才能查询详情。")
            } else if let info = model.current {
                TabSwitcher(detail: detail)
                switch detail.tab {
                case .purity:
                    PuritySection(info: info, detail: detail)
                    AttributeSection(detail: detail.detail)
                case .route:
                    RouteSection(detail: detail)
                }
            } else {
                Notice(symbol: "network.slash", text: "还没有出口信息。")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(width: 310, alignment: .leading)
    }
}

private struct TabSwitcher: View {
    @ObservedObject var detail: DetailStore

    var body: some View {
        HStack(spacing: 2) {
            tab(.purity, "纯净度", "sparkles", badge: detail.detail.map { "\($0.score)" })
            tab(.route, "线路追踪", "point.topleft.down.to.point.bottomright.curvepath",
                badge: detail.tracing ? "…" : (detail.segments.isEmpty ? nil : "\(detail.hops.count) 跳"))
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
    }

    private func tab(_ t: DetailStore.Tab, _ title: String, _ symbol: String, badge: String?) -> some View {
        let on = detail.tab == t
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { detail.tab = t }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12, weight: on ? .semibold : .medium))
                if let badge {
                    Text(badge).font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.primary.opacity(0.1) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct TopBar: View {
    let info: IPInfo?
    let busy: Bool
    var onBack: () -> Void
    var onReload: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    Text("返回")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
            }
            .buttonStyle(.plain)
            Spacer()
            if let info {
                Text("\(flagEmoji(info.countryCode)) \(info.ip)")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer()
            Button(action: onReload) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .opacity(busy ? 0.4 : 1)
            .help("重新查询")
        }
    }
}

private struct DetailSection<Content: View>: View {
    var title: String? = nil
    var symbol: String = ""
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                HStack(spacing: 5) {
                    Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let trailing { trailing }
                }
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
    }
}

private struct Notice: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.045)))
    }
}

private func levelColor(_ l: IPDetail.Level) -> Color {
    switch l {
    case .clean: return Color(red: 0.20, green: 0.74, blue: 0.42)
    case .good: return Color(red: 0.16, green: 0.66, blue: 0.70)
    case .fair: return .orange
    case .poor: return .red
    }
}

// MARK: 纯净度

private struct PuritySection: View {
    let info: IPInfo
    @ObservedObject var detail: DetailStore

    var body: some View {
        DetailSection {
            HStack(spacing: 14) {
                ScoreRing(score: detail.detail?.score, level: detail.detail?.level, loading: detail.loading)
                VStack(alignment: .leading, spacing: 5) {
                    if let d = detail.detail {
                        Text(d.levelName)
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(levelColor(d.level))
                        HStack(spacing: 5) {
                            Pill(text: info.kind.rawValue, color: Color(nsColor: info.kind.color))
                            if let n = d.native {
                                Pill(text: n ? "原生 IP" : "广播 IP", color: n ? .blue : .orange)
                            }
                        }
                    } else if detail.loading {
                        Text("正在评估…").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                        Text("查询 4 个数据源").font(.system(size: 11)).foregroundStyle(.tertiary)
                    } else {
                        Text("查询失败").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                        Text("稍后点右上角重试").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            if let d = detail.detail {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(d.flags) { FlagChip(flag: $0) }
                }
                if d.deductions.isEmpty {
                    Label("各数据源都没有发现风险标记", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(levelColor(.clean))
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(d.deductions) { x in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("−\(x.points)")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(x.points >= 20 ? .red : .orange)
                                    .frame(width: 26, alignment: .trailing)
                                Text(x.reason).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct ScoreRing: View {
    let score: Int?
    let level: IPDetail.Level?
    let loading: Bool

    var body: some View {
        let color = level.map(levelColor) ?? .secondary
        ZStack {
            Circle().stroke(Color.primary.opacity(0.09), lineWidth: 7)
            Circle()
                .trim(from: 0, to: CGFloat(score ?? 0) / 100)
                .stroke(AngularGradient(colors: [color.opacity(0.55), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * Double(score ?? 0) / 100)),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: score)
            if let score {
                VStack(spacing: -2) {
                    Text("\(score)").font(.system(size: 21, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("分").font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                }
            } else if loading {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "questionmark").foregroundStyle(.secondary)
            }
        }
        .frame(width: 64, height: 64)
    }
}

private struct Pill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

private struct FlagChip: View {
    let flag: RiskFlag

    var body: some View {
        let (symbol, color): (String, Color) = switch flag.hit {
        case true?: ("exclamationmark.triangle.fill", .red)
        case false?: ("checkmark.circle.fill", levelColor(.clean))
        case nil: ("minus.circle", .secondary)
        }
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(color)
            Text(flag.label).font(.system(size: 11, weight: .medium))
                .foregroundStyle(flag.hit == true ? Color.red : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(flag.hit == nil ? 0.06 : 0.11)))
        .help(flag.hit == nil ? "没有数据" : (flag.hit! ? "命中" : "未命中"))
    }
}

// MARK: IP 属性

private struct AttributeSection: View {
    let detail: IPDetail?

    var body: some View {
        if let d = detail {
            DetailSection(title: "IP 属性", symbol: "list.bullet.rectangle") {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    if let n = d.native {
                        row("IP 类型", n ? "原生 IP" : "广播 IP", note: placeNote(d))
                    }
                    if let t = d.networkType { row("网络", t) }
                    if let r = d.risk {
                        GridRow(alignment: .firstTextBaseline) {
                            label("风险值")
                            HStack(spacing: 6) {
                                RiskBar(value: r).frame(width: 70, height: 5)
                                Text("\(r) / 100").font(.system(size: 12)).monospacedDigit()
                            }
                        }
                    }
                    if let n = d.devices, n > 0 { row("设备数", "近期约 \(n) 台设备使用") }
                    if let c = d.cidr { row("IP 段", [c, d.rir ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")) }
                    if let r = d.reverse { row("反向解析", r) }
                    if let t = d.timezone { row("时区", t) }
                }
                Text("评分由 NetBar 根据 \(d.sources.joined(separator: "、")) 的标记估算，仅供参考。"
                     + (d.failed.isEmpty ? "" : "\(d.failed.joined(separator: "、")) 本次没有返回数据。"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func placeNote(_ d: IPDetail) -> String? {
        guard let a = d.asnCountry, let g = d.geoCountry else { return nil }
        let an = Lookup.countryName(code: a, fallback: a), gn = Lookup.countryName(code: g, fallback: g)
        return a.uppercased() == g.uppercased() ? "注册地和定位都在\(gn)" : "注册地 \(an) · 定位 \(gn)"
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private func row(_ k: String, _ v: String, note: String? = nil) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            label(k)
            VStack(alignment: .leading, spacing: 1) {
                Text(v).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                if let note { Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct RiskBar: View {
    let value: Int
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(LinearGradient(colors: [.green, .yellow, .orange, .red], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(5, g.size.width * CGFloat(value) / 100))
            }
        }
    }
}

// MARK: 线路

private struct RouteSection: View {
    @ObservedObject var detail: DetailStore

    var body: some View {
        DetailSection(title: "本机 → \(detail.ip ?? "出口")", symbol: "arrow.triangle.turn.up.right.diamond",
                      trailing: AnyView(status)) {
            let segs = detail.segments
            if segs.isEmpty {
                HStack(spacing: 8) {
                    if detail.tracing { ProgressView().controlSize(.small) }
                    Text(detail.tracing ? "正在探测第一跳…" : (detail.traceFailed ? "路由追踪没能运行" : "还没有结果"))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(segs.enumerated()), id: \.element.id) { i, s in
                        SegmentRow(segment: s, isLast: i == segs.count - 1 && !detail.tracing)
                    }
                    if detail.tracing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.mini).frame(width: 14)
                            Text("继续探测…").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                    }
                }
            }
            if let note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var status: some View {
        Group {
            if detail.tracing {
                Text("第 \(detail.hops.count) 跳").font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit()
            } else if detail.traceFinished {
                Button("重新追踪") { detail.startTrace() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }
        }
    }

    private var note: String? {
        guard detail.traceFinished || detail.tracing else { return nil }
        var parts = ["从本机直连到出口 IP 的路径，不经过系统代理。"]
        if detail.usesFakeIP {
            parts.append("检测到代理软件的 TUN 虚拟网卡，探测包被它接管，路径可能不完整。")
        } else if detail.traceFinished && !detail.reachedTarget && !detail.hops.isEmpty {
            parts.append("终点没有回应探测（很多服务器会屏蔽），最后几跳可能显示为未响应。")
        }
        return parts.joined()
    }
}

private struct SegmentRow: View {
    let segment: RouteSegment
    let isLast: Bool

    private var color: Color {
        switch segment.kind {
        case .local, .carrier, .hidden: return .secondary
        case .network: return .blue
        case .backbone: return .purple
        case .premium: return Color(red: 0.85, green: 0.6, blue: 0.1)
        case .destination: return Color(red: 0.20, green: 0.74, blue: 0.42)
        }
    }

    private var symbol: String {
        switch segment.kind {
        case .local: return "wifi.router"
        case .carrier: return "building.2"
        case .hidden: return "eye.slash"
        case .network: return "globe"
        case .backbone, .premium: return "point.3.connected.trianglepath.dotted"
        case .destination: return "flag.checkered"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(color.opacity(0.16)).frame(width: 20, height: 20)
                    Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
                }
                if !isLast {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1.5).frame(minHeight: 14)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if !segment.countryCode.isEmpty { Text(flagEmoji(segment.countryCode)).font(.system(size: 11)) }
                    Text(segment.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1).truncationMode(.tail)
                    if let tag = segment.tag {
                        Text(tag)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(color)
                            .padding(.horizontal, 5).padding(.vertical, 1.5)
                            .background(Capsule().fill(color.opacity(0.15)))
                            .fixedSize()
                    }
                    Spacer(minLength: 4)
                    if let r = segment.rtt {
                        Text(r < 10 ? String(format: "%.1f ms", r) : "\(Int(r.rounded())) ms")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(rttColor(r))
                            .fixedSize()
                    }
                }
                Text([segment.detail, segment.hopRange].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .padding(.bottom, isLast ? 0 : 7)
        }
        .fixedSize(horizontal: false, vertical: true)   // 连接线只占自身高度，不被拉伸
    }

    private func rttColor(_ r: Double) -> Color {
        r < 80 ? .secondary : (r < 200 ? .orange : .red)
    }
}
