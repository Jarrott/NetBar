// NetBar — macOS 菜单栏网络出口监听
// 在菜单栏显示当前出口 IP 的「国家-线路类型」，例如：韩国 [家宽]
import Cocoa
import SwiftUI
import Network
import SystemConfiguration
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let model = Model()
    private var timer: Timer?
    // 快速检测出口：每 3 秒只取一次出口 IP，变了立即完整检测
    private var quickTimer: Timer?
    private var quickInFlight = false
    private var quickIPs: [String: String] = [:]
    private var lastQuickTrigger: Date?
    private let pathMonitor = NWPathMonitor()
    private var dynStore: SCDynamicStore?
    private var pendingRefresh: DispatchWorkItem?
    private var requestSeq = 0

    private var cardHost: NSHostingView<CardContainer>!
    private let detail = DetailStore()
    private var refreshItem: NSMenuItem!
    private var copyItem: NSMenuItem!
    private var restoreItem: NSMenuItem!
    private var settingsMenu = NSMenu()

    /// 用户手动放行的出口 IP：在 IP 变化之前不再因为它断网
    private var allowedIP: String?
    /// 已经提醒过「未安装断网组件」的 IP，避免每次轮询都弹通知
    private var warnedIP: String?

    // 应用内升级
    private var pendingRelease: ReleaseInfo?
    private var updateTimer: Timer?
    private var updateItem: NSMenuItem!

    // WebRTC
    private var webrtcItem: NSMenuItem!
    private var webrtcMenu = NSMenu()
    private var webrtcCheckedAt: Date?
    private var webrtcCheckedIP: String?
    private var webrtcCheckSeq = 0
    private var webrtcWarnedIP: String?
    private var autoProbeWork: DispatchWorkItem?
    private var autoProbeAttempt = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            b.imagePosition = .imageRight
            b.imageHugsTitle = true
        }
        buildMenu()
        updateTitle()
        model.localAddresses = LocalNet.addresses()

        // 上次退出时如果还处于断网状态，pf 规则仍然生效，这里同步回来
        Task { @MainActor in
            let st = await Self.background { KillSwitch.status() }
            self.model.helperInstalled = st != .notInstalled
            if st == .blocked {
                self.model.blocked = true
                self.model.blockReason = Guard.manualBlock ? "手动断网" : "上次运行时已断网"
                self.model.blockedAt = Date()
                self.autoProbeAttempt = 0
                self.scheduleAutoProbe()
                self.updateTitle()
                self.resizeCard()
            }
            self.syncGuard()
            self.startPathMonitor()
            self.startProxyWatcher()
            self.restartTimer()
            self.startQuickCheck()
            self.refresh()

            // 打开软件时自动安装（或更新）断网组件；用户取消过就不再自动弹出
            let needsInstall = st == .notInstalled || !KillSwitch.helperUpToDate()
            let wantsHelper = Guard.enabled || WebRTC.mode != .allow
            if wantsHelper && needsInstall && !Guard.installDeclined && KillSwitch.bundledHelper != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.installHelper(auto: true) }
            } else {
                self.syncWebRTCRules()
            }
            self.startUpdateChecks()
        }
    }

    // MARK: 应用内升级

    /// 启动 5 秒后检查一次，之后每 6 小时检查一次
    private func startUpdateChecks() {
        updateTimer?.invalidate()
        guard Updater.autoCheck else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.checkForUpdates(manual: false) }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkForUpdates(manual: false) }
        }
        RunLoop.main.add(t, forMode: .common)
        updateTimer = t
    }

    @objc private func checkForUpdatesFromMenu() { checkForUpdates(manual: true) }

    private func checkForUpdates(manual: Bool) {
        guard !model.blocked, !model.updating else {
            if manual && model.blocked { alert("暂时无法检查更新", "当前处于断网状态。") }
            return
        }
        Task { @MainActor in
            do {
                let r = try await Updater.fetchLatest()
                if Updater.isNewer(r.version, than: Updater.currentVersion) {
                    self.pendingRelease = r
                    self.model.updateVersion = r.version
                    self.model.updatePage = r.pageURL
                    self.model.updateError = nil
                    self.debugLog("[update] 发现新版本 \(r.version)（当前 \(Updater.currentVersion)）")
                    if ProcessInfo.processInfo.environment["NETBAR_DEBUG_AUTO_UPDATE"] != nil { self.startUpdate() }
                } else {
                    self.pendingRelease = nil
                    self.model.updateVersion = nil
                    self.debugLog("[update] 已是最新版本 \(Updater.currentVersion)")
                    if manual { self.alert("已是最新版本", "NetBar \(Updater.currentVersion) 是目前的最新版本。") }
                }
            } catch {
                self.debugLog("[update] 检查失败：\(error.localizedDescription)")
                if manual { self.alert("检查更新失败", error.localizedDescription) }
            }
            self.resizeCard()
        }
    }

    @objc private func startUpdate() {
        guard let r = pendingRelease, !model.updating else { return }
        model.updating = true
        model.updateError = nil
        resizeCard()
        Task { @MainActor in
            do {
                let app = try await Updater.download(r)
                self.debugLog("[update] 已下载并校验 \(r.version)，准备替换并重启")
                try Updater.installAndRelaunch(app)
                NSApp.terminate(nil)
            } catch {
                self.model.updating = false
                self.model.updateError = error.localizedDescription
                self.debugLog("[update] 升级失败：\(error.localizedDescription)")
                self.resizeCard()
            }
        }
    }

    private func openReleasePage() {
        NSWorkspace.shared.open(model.updatePage ?? Updater.releasesPage)
    }

    /// 把防护设置同步到卡片
    private func syncGuard() {
        model.guardEnabled = Guard.enabled
        model.guardSummary = Guard.summary
        model.trustedASNs = Set(Guard.allowedExits.keys)
        updateTitle()
        resizeCard()
    }

    nonisolated static func background<T: Sendable>(_ f: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated) { f() }.value
    }

    // MARK: 监听

    /// 网络接口变化（Wi-Fi 切换、网线插拔、VPN/TUN 上线等）
    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handlePath(path) }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "netbar.path"))
    }

    private func handlePath(_ path: NWPath) {
        let ok = path.status == .satisfied
        var kinds: [String] = []
        if path.usesInterfaceType(.wifi) { kinds.append("Wi-Fi") }
        if path.usesInterfaceType(.wiredEthernet) { kinds.append("有线") }
        if path.usesInterfaceType(.cellular) { kinds.append("蜂窝") }
        if path.usesInterfaceType(.other) { kinds.append("VPN/其他") }
        var names: [String] = []
        for i in path.availableInterfaces where !names.contains(i.name) { names.append(i.name) }
        model.interfaceDesc = (kinds.isEmpty ? "—" : kinds.joined(separator: " + "))
            + (names.isEmpty ? "" : "（\(names.joined(separator: ", "))）")
        let changed = ok != model.online
        model.online = ok
        model.localAddresses = LocalNet.addresses()
        quickIPs = [:]          // 网络变化本身会触发完整检测，快速检测从新的出口重新开始比较
        webrtcCheckedAt = nil   // 线路可能变了（例如打开 / 关闭 TUN），下次刷新时重新检测 WebRTC
        if !ok {
            updateTitle()
        } else if changed || model.current != nil {
            if WebRTC.mode == .bind { syncWebRTCRules() }   // 新插上的网卡也要拦截
            scheduleRefresh(after: 1.5)
        }
    }

    /// 系统代理 / 全局 IPv4 / DNS 设置变化（例如打开或关闭 Clash 的系统代理）
    private func startProxyWatcher() {
        var ctx = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil)
        guard let store = SCDynamicStoreCreate(nil, "NetBar" as CFString, { _, _, info in
            guard let info else { return }
            let me = Unmanaged<AppDelegate>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { me.scheduleRefresh(after: 1.0) } }
        }, &ctx) else { return }
        let keys = ["State:/Network/Global/Proxies", "State:/Network/Global/IPv4",
                    "State:/Network/Global/DNS"] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, nil)
        if let src = SCDynamicStoreCreateRunLoopSource(nil, store, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        }
        dynStore = store
    }

    private func restartTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: Prefs.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = min(5, Prefs.interval * 0.1)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 代理软件切换节点不会改动本机任何网络设置，系统不会通知，只能靠主动检查发现
    private func startQuickCheck() {
        quickTimer?.invalidate()
        quickTimer = nil
        quickIPs = [:]
        guard Prefs.quickCheck else { return }
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.quickCheck() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        quickTimer = t
    }

    private func quickCheck() {
        guard model.online, !model.blocked, !model.refreshing, !quickInFlight, model.current != nil else { return }
        quickInFlight = true
        Task { @MainActor in
            defer { self.quickInFlight = false }
            guard let r = await Lookup.quickIP(), !self.model.blocked else { return }
            // 只和同一来源上一次的结果比较：分流规则可能让不同网站走不同节点，和完整检测的 IP 不一定相同
            let prev = self.quickIPs[r.source]
            self.quickIPs[r.source] = r.ip
            guard let prev, prev != r.ip else { return }
            self.debugLog("[quick] 出口变化 \(prev) → \(r.ip)（\(r.source)），立即完整检测")
            // 负载均衡类节点每次请求出口都可能不同，至少间隔 6 秒，避免频繁查询被限流
            let wait = self.lastQuickTrigger.map { 6 - Date().timeIntervalSince($0) } ?? 0
            self.lastQuickTrigger = Date().addingTimeInterval(max(0, wait))
            if wait > 0 { self.scheduleRefresh(after: wait) } else { self.refresh() }
        }
    }

    private func scheduleRefresh(after delay: TimeInterval) {
        pendingRefresh?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pendingRefresh = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    // MARK: 刷新

    @objc private func refresh() {
        model.localAddresses = LocalNet.addresses()
        if model.blocked {
            if model.probing { return }   // 「检测并恢复」正在短暂放行
            // 断网期间出口请求本来就发不出去，只确认防火墙规则是否还在（例如重启后会失效）
            Task { @MainActor in
                if await Self.background({ KillSwitch.status() }) == .open, !self.model.probing {
                    self.model.blocked = false
                    self.cancelAutoProbe()
                    self.updateTitle()
                    self.refresh()
                }
            }
            return
        }
        guard model.online else { updateTitle(); return }
        requestSeq += 1
        let seq = requestSeq
        model.refreshing = true
        let start = Date()
        Task { @MainActor [weak self] in
            let result: Result<IPInfo, Error>
            do { result = .success(try await Lookup.fetch()) }
            catch { result = .failure(error) }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            guard let self, seq == self.requestSeq else { return }
            self.apply(result, ms: ms)
        }
    }

    private func apply(_ result: Result<IPInfo, Error>, ms: Int) {
        model.refreshing = false
        model.lastUpdate = Date()
        switch result {
        case .success(let info):
            let old = model.current
            model.current = info
            model.lastError = nil
            model.latencyMs = ms
            if old?.ip != info.ip {
                model.history.insert(HistoryEntry(date: Date(), info: info), at: 0)
                if model.history.count > 15 { model.history.removeLast() }
                if let old, Prefs.notifyOnChange { notifyChange(from: old, to: info) }
            }
            checkGuard(info)
            if !model.blocked { checkWebRTCIfNeeded(info.ip) }
        case .failure(let err):
            model.lastError = err.localizedDescription
        }
        updateTitle()
        resizeCard()
    }

    private func notifyChange(from old: IPInfo, to new: IPInfo) {
        notify("出口 IP 已变化",
               "\(old.country)-\(old.kind.rawValue) → \(new.country)-\(new.kind.rawValue)  \(new.ip)")
    }

    /// 不依赖通知权限：用 osascript 弹系统通知
    private func notify(_ title: String, _ body: String) {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "'") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "display notification \"\(esc(body))\" with title \"\(esc(title))\""]
        try? p.run()
    }

    // MARK: 安全防护

    private func checkGuard(_ info: IPInfo) {
        if allowedIP != nil && allowedIP != info.ip {
            allowedIP = nil
            model.allowedReason = nil
        }
        guard let reason = Guard.dangerReason(info) else {
            model.guardWarning = nil
            return
        }
        if info.ip == allowedIP { return }   // 用户已手动放行这个 IP
        debugLog("[guard] 危险出口：\(reason) helperInstalled=\(model.helperInstalled)")
        engageBlock(reason: reason, info: info)
    }

    private func engageBlock(reason: String, info: IPInfo?) {
        guard !model.blocked else { return }
        guard model.helperInstalled else {
            model.guardWarning = "检测到危险出口：\(reason)，但还没有安装断网组件，无法自动断网。"
            if warnedIP != info?.ip {
                warnedIP = info?.ip
                notify("⚠️ 检测到危险出口", "\(reason)。安装断网组件后才能自动断网。")
            }
            resizeCard()
            return
        }
        Task { @MainActor in
            let ok = await Self.background { KillSwitch.block() }
            if ok {
                self.model.blocked = true
                self.model.blockReason = reason
                self.model.blockedAt = Date()
                self.model.blockedIP = info?.ip
                self.model.guardWarning = nil
                self.model.allowedReason = nil
                self.model.probeNote = nil
                Guard.manualBlock = reason == "手动断网"
                self.autoProbeAttempt = 0
                self.scheduleAutoProbe()
                let next = Guard.autoRecover && !Guard.manualBlock ? "1 分钟后自动检测，安全就自动恢复。" : "切换节点后在 NetBar 里点「检测并恢复」。"
                self.notify("⛔️ 已断开出口网络", "\(reason)  \(info?.ip ?? "")。\(next)")
            } else {
                self.model.guardWarning = "检测到危险出口：\(reason)，但断网失败。请尝试重新安装断网组件。"
                self.model.helperInstalled = KillSwitch.status() != .notInstalled
            }
            self.updateTitle()
            self.resizeCard()
        }
    }

    @objc private func restoreNetwork() {
        Task { @MainActor in
            let ok = await Self.background { KillSwitch.unblock() }
            guard ok else {
                self.alert("恢复放行失败", "无法调用断网组件。可以在「设置 → 安全防护」里卸载后重新安装。")
                return
            }
            self.allowedIP = self.model.blockedIP
            self.model.allowedReason = self.model.blockReason.map { "已手动放行当前出口（\($0)）。出口 IP 变化后会重新检查。" }
            self.model.blocked = false
            self.model.blockReason = nil
            self.model.blockedAt = nil
            self.model.blockedIP = nil
            self.model.probeNote = nil
            self.cancelAutoProbe()
            self.updateTitle()
            self.resizeCard()
            self.scheduleRefresh(after: 1.0)
        }
    }

    /// 断网期间短暂放行，检测当前出口：安全就保持恢复，不安全或检测不到就立即重新断网。
    /// 断网时所有出站连接（包括代理连到节点的连接）都发不出去，不放行就无法知道新节点是否可用。
    @objc private func probeAndRestore() { probe(auto: false) }

    private func probe(auto: Bool) {
        guard model.blocked, !model.probing else { return }
        cancelAutoProbe()
        model.probing = true
        model.probeNote = nil
        resizeCard()
        Task { @MainActor in
            defer {
                self.model.probing = false
                if self.model.blocked {
                    // 仍然断网：自动检测按间隔继续；手动点的检测之后也重新开始计时
                    if auto { self.autoProbeAttempt += 1 }
                    self.scheduleAutoProbe()
                    if auto, let n = self.model.probeNote {
                        self.model.probeNote = "自动检测 \(Fmt.hm.string(from: Date()))：" + n
                    }
                }
                self.updateTitle()
                self.resizeCard()
            }
            guard await Self.background({ KillSwitch.unblock() }) else {
                self.alert("检测失败", "无法调用断网组件。可以在「设置 → 安全防护」里卸载后重新安装。")
                return
            }
            let opened = Date()
            func seconds() -> String { String(format: "%.1f", Date().timeIntervalSince(opened)) }

            // 先用快速检测看出口有没有变：没变就不必再做完整查询，放行时间最短
            let quick = await Lookup.quickIP()
            debugLog("[probe] 快速检测：\(quick?.ip ?? "无") 拦截的是 \(self.model.blockedIP ?? "-")")
            var info: IPInfo?
            if let q = quick, q.ip == self.model.blockedIP, let c = self.model.current, c.ip == q.ip {
                info = c
            } else if quick != nil {
                info = await Self.withTimeout(8) { try? await Lookup.fetch() } ?? nil
            }

            guard let info else {
                await self.reblock(reason: self.model.blockReason ?? "检测不到出口", info: nil)
                self.model.probeNote = "没有检测到出口（放行 \(seconds()) 秒）：代理可能还没连上新节点，已重新断网。稍后再试。"
                return
            }
            if let reason = Guard.dangerReason(info) {
                let same = info.ip == self.model.blockedIP
                await self.reblock(reason: reason, info: info)
                self.model.probeNote = same
                    ? "出口还是 \(info.ip)，节点没有切换成功，已重新断网（放行 \(seconds()) 秒）。"
                    : "新出口 \(info.ip)（\(info.country)-\(info.kind.rawValue)）仍不安全，已重新断网（放行 \(seconds()) 秒）。"
                self.apply(.success(info), ms: 0)
                return
            }
            // 安全：保持放行
            debugLog("[probe] 安全，恢复：\(info.ip)，放行检测用了 \(seconds()) 秒")
            self.allowedIP = nil
            self.model.allowedReason = nil
            self.model.blocked = false
            self.model.blockReason = nil
            self.model.blockedAt = nil
            self.model.blockedIP = nil
            self.model.probeNote = nil
            Guard.manualBlock = false
            self.apply(.success(info), ms: 0)
            self.notify(auto ? "✅ 已自动恢复网络" : "✅ 网络已恢复",
                        "检测到安全的出口 \(info.country)-\(info.kind.rawValue)  \(info.ip)")
        }
    }

    /// 自动断网后按间隔安排下一次自动检测；手动断网、关闭了自动恢复时不安排
    private func scheduleAutoProbe() {
        autoProbeWork?.cancel()
        autoProbeWork = nil
        guard model.blocked, Guard.autoRecover, !Guard.manualBlock, model.helperInstalled else {
            model.nextAutoProbe = nil
            return
        }
        let delay = Self.debugAutoDelay ?? Guard.autoRecoverDelay(attempt: autoProbeAttempt)
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.model.blocked else { return }
                self.debugLog("[auto] 第 \(self.autoProbeAttempt + 1) 次自动检测")
                self.probe(auto: true)
            }
        }
        autoProbeWork = w
        model.nextAutoProbe = Date().addingTimeInterval(delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func cancelAutoProbe() {
        autoProbeWork?.cancel()
        autoProbeWork = nil
        model.nextAutoProbe = nil
    }

    /// 调试用：NETBAR_DEBUG_AUTO_DELAY=秒 缩短自动检测间隔
    private static let debugAutoDelay = ProcessInfo.processInfo.environment["NETBAR_DEBUG_AUTO_DELAY"].flatMap(TimeInterval.init)

    /// 检测后发现出口仍不安全：重新断网，并记录新的原因和 IP
    private func reblock(reason: String, info: IPInfo?) async {
        let ok = await Self.background { KillSwitch.block() }
        debugLog("[probe] 重新断网：\(reason) ok=\(ok)")
        if !ok {
            model.blocked = false
            model.guardWarning = "检测到危险出口：\(reason)，但重新断网失败。请尝试重新安装断网组件。"
            return
        }
        model.blockReason = reason
        model.blockedAt = Date()
        if let info { model.blockedIP = info.ip }
    }

    nonisolated static func withTimeout<T: Sendable>(_ seconds: TimeInterval,
                                                      _ op: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { g in
            g.addTask { await op() }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
    }

    @objc private func manualBlock() {
        engageBlock(reason: "手动断网", info: model.current)
    }

    @objc private func installHelperFromMenu() { installHelper(auto: false) }

    private func installHelper(auto: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        if let err = KillSwitch.runInstaller(install: true) {
            if err == "已取消" {
                if auto { Guard.installDeclined = true }
            } else {
                alert("安装断网组件失败", err)
            }
        } else {
            Guard.installDeclined = false
            model.helperInstalled = KillSwitch.status() != .notInstalled
            model.guardWarning = nil
            syncWebRTCRules()
            if model.helperInstalled {
                notify("🛡️ 断网组件已就绪", "出口命中危险条件时会自动断网：\(Guard.summary)")
            } else {
                alert("安装断网组件失败", "安装完成但无法调用，请检查 /etc/sudoers.d/netbar。")
            }
            refresh()
        }
        resizeCard()
    }

    @objc private func uninstallHelper() {
        NSApp.activate(ignoringOtherApps: true)
        if let err = KillSwitch.runInstaller(install: false) {
            if err != "已取消" { alert("卸载断网组件失败", err) }
            return
        }
        model.helperInstalled = false
        model.blocked = false
        Guard.installDeclined = true   // 主动卸载后，启动时不再自动安装
        WebRTC.mode = .allow           // 卸载时 WebRTC 规则也一起清掉了
        model.webrtcMode = .allow
        webrtcCheckedAt = nil
        updateTitle()
        refresh()
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: 菜单栏标题

    private func updateTitle() {
        guard let button = statusItem.button else { return }
        var text = ""
        var image: NSImage?

        if model.blocked {
            text = model.current.map { (Prefs.showFlag ? flagEmoji($0.countryCode) + " " : "") + $0.country } ?? ""
            image = StatusBadge.image(text: "已断网", color: .systemRed)
        } else if !model.online {
            text = "无网络"
            image = StatusBadge.symbol("wifi.slash")
        } else if let c = model.current {
            if Prefs.showFlag { text = flagEmoji(c.countryCode) + " " }
            text += c.country
            if Prefs.showCity, !c.city.isEmpty, c.city != c.country { text += "·" + c.city }
            if Prefs.showIP { text += "  " + c.ip }
            if model.lastError != nil { text = "⚠︎ " + text }   // 仍显示上一次成功的结果
            // 信任过的出口只显示绿点；卡片里的线路类型照常显示
            image = Guard.isAllowed(c) ? StatusBadge.dot()
                                       : StatusBadge.image(text: c.kind.rawValue, color: c.kind.color)
        } else if model.lastError != nil {
            text = "检测失败"
            image = StatusBadge.symbol("exclamationmark.triangle")
        } else {
            text = "检测中"
            image = StatusBadge.symbol("globe")
        }

        button.title = text.isEmpty ? "" : text + " "
        button.image = image
        button.toolTip = model.current.map {
            "\($0.ip)\n\($0.isp)\n\($0.asn)\n\($0.kind.rawValue)" + (Guard.isAllowed($0) ? " · 可信出口" : "")
        }
        debugLog("[title] \(text) [\(model.blocked ? "已断网" : model.current?.kind.rawValue ?? "-")]")
    }

    private func debugLog(_ s: String) {
        if ProcessInfo.processInfo.environment["NETBAR_DEBUG"] != nil { print(s); fflush(stdout) }
    }

    // MARK: 菜单

    private func buildMenu() {
        let m = NSMenu()
        m.delegate = self
        m.autoenablesItems = false

        cardHost = NSHostingView(rootView: CardContainer(
            model: model,
            detail: detail,
            onCopy: { [weak self] s in self?.copy(s) },
            onRestore: { [weak self] in self?.restoreNetwork() },
            onProbe: { [weak self] in self?.probeAndRestore() },
            onAllowExit: { [weak self] in self?.allowCurrentExit() },
            onInstall: { [weak self] in self?.installHelper(auto: false) },
            onUpdate: { [weak self] in self?.startUpdate() },
            onOpenRelease: { [weak self] in self?.openReleasePage() },
            onLayout: { [weak self] in self?.resizeCard() }))
        let cardItem = NSMenuItem()
        cardItem.view = cardHost
        m.addItem(cardItem)
        resizeCard()

        m.addItem(.separator())
        updateItem = item("升级到新版本", "arrow.down.circle", #selector(startUpdate))
        m.addItem(updateItem)
        restoreItem = item("检测并恢复网络", "checkmark.shield", #selector(probeAndRestore))
        m.addItem(restoreItem)
        refreshItem = item("立即刷新", "arrow.clockwise", #selector(refresh), key: "r")
        m.addItem(refreshItem)
        copyItem = item("复制出口 IP", "doc.on.doc", #selector(copyIP), key: "c")
        m.addItem(copyItem)
        webrtcItem = item("WebRTC", "video", nil)
        webrtcItem.submenu = webrtcMenu
        m.addItem(webrtcItem)

        m.addItem(.separator())
        let settings = item("设置", "gearshape", nil)
        settings.submenu = settingsMenu
        m.addItem(settings)
        m.addItem(item("检查更新…", "arrow.triangle.2.circlepath", #selector(checkForUpdatesFromMenu)))
        m.addItem(item("退出 NetBar", "power", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))

        statusItem.menu = m
    }

    private func item(_ title: String, _ symbol: String, _ action: Selector?, key: String = "",
                      target: AnyObject? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = target ?? self
        it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        showImage(it)
        return it
    }

    /// macOS 27 起系统默认隐藏菜单项图标，需要明确要求显示
    private func showImage(_ it: NSMenuItem) {
        if #available(macOS 27.0, *) { it.preferredImageVisibility = .visible }
    }

    private func resizeCard() {
        guard let h = cardHost else { return }
        h.layoutSubtreeIfNeeded()
        h.frame = NSRect(origin: .zero, size: h.fittingSize)
    }

    /// 菜单关闭后卡片翻回正面（不播放动画），下次打开先看到概览
    func menuDidClose(_ menu: NSMenu) {
        guard menu === statusItem.menu, detail.showing else { return }
        detail.animateNextFlip = false
        detail.showing = false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        resizeCard()
        refreshItem.isEnabled = model.online && !model.blocked
        copyItem.isEnabled = model.current != nil
        restoreItem.isHidden = !model.blocked
        restoreItem.isEnabled = !model.probing
        updateItem.isHidden = model.updateVersion == nil
        updateItem.isEnabled = !model.updating
        updateItem.title = model.updating ? "正在升级…" : "升级到 \(model.updateVersion ?? "")"
        rebuildWebRTCMenu()
        rebuildSettings()
    }

    private func rebuildSettings() {
        let sm = settingsMenu
        sm.removeAllItems()
        sm.autoenablesItems = false

        let header = NSMenuItem(title: "刷新间隔", action: nil, keyEquivalent: "")
        header.isEnabled = false
        sm.addItem(header)
        for (t, v) in [("10 秒", 10.0), ("30 秒", 30.0), ("1 分钟", 60.0), ("5 分钟", 300.0)] {
            let it = NSMenuItem(title: t, action: #selector(setInterval(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = v
            it.state = Prefs.interval == v ? .on : .off
            it.indentationLevel = 1
            sm.addItem(it)
        }
        let quick = NSMenuItem(title: "快速检测出口变化", action: #selector(toggleQuickCheck), keyEquivalent: "")
        quick.target = self
        quick.state = Prefs.quickCheck ? .on : .off
        quick.toolTip = "每 3 秒检查一次出口 IP（只取 IP，流量很小），代理切换节点后几秒内就能发现并触发防护"
        if #available(macOS 14.4, *) { quick.subtitle = "每 3 秒检查，节点切换几秒内发现" }
        sm.addItem(quick)

        sm.addItem(.separator())
        let disp = NSMenuItem(title: "菜单栏显示", action: nil, keyEquivalent: "")
        disp.isEnabled = false
        sm.addItem(disp)
        for (title, key) in [("国旗", "showFlag"), ("城市", "showCity"), ("IP 地址", "showIP")] {
            let it = NSMenuItem(title: title, action: #selector(togglePref(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
            it.state = Prefs.d.bool(forKey: key) ? .on : .off
            it.indentationLevel = 1
            sm.addItem(it)
        }

        sm.addItem(.separator())
        let guardItem = NSMenuItem(title: "安全防护", action: nil, keyEquivalent: "")
        guardItem.image = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: nil)
        showImage(guardItem)
        guardItem.submenu = buildGuardMenu()
        sm.addItem(guardItem)

        sm.addItem(.separator())
        let notify = NSMenuItem(title: "IP 变化时通知", action: #selector(togglePref(_:)), keyEquivalent: "")
        notify.target = self
        notify.representedObject = "notifyOnChange"
        notify.state = Prefs.notifyOnChange ? .on : .off
        sm.addItem(notify)
        let login = NSMenuItem(title: "开机启动", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        sm.addItem(login)
        let auto = NSMenuItem(title: "自动检查更新", action: #selector(toggleAutoUpdate), keyEquivalent: "")
        auto.target = self
        auto.state = Updater.autoCheck ? .on : .off
        sm.addItem(auto)

        sm.addItem(.separator())
        let ver = NSMenuItem(title: "NetBar \(Updater.currentVersion)", action: nil, keyEquivalent: "")
        ver.isEnabled = false
        sm.addItem(ver)
    }

    @objc private func toggleQuickCheck() {
        Prefs.quickCheck.toggle()
        startQuickCheck()
    }

    @objc private func toggleAutoUpdate() {
        Updater.autoCheck.toggle()
        startUpdateChecks()
    }

    private func buildGuardMenu() -> NSMenu {
        let gm = NSMenu()
        gm.autoenablesItems = false
        func toggle(_ title: String, _ key: String, _ on: Bool, indent: Int = 0) {
            let it = NSMenuItem(title: title, action: #selector(toggleGuard(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
            it.state = on ? .on : .off
            it.indentationLevel = indent
            gm.addItem(it)
        }
        func header(_ t: String) {
            let it = NSMenuItem(title: t, action: nil, keyEquivalent: "")
            it.isEnabled = false
            gm.addItem(it)
        }

        toggle("危险出口时自动断网", "enabled", Guard.enabled)
        toggle("断网后自动检测，安全就恢复", "autoRecover", Guard.autoRecover)
        gm.items.last?.toolTip = "自动断网后 1 分钟、3 分钟，之后每 5 分钟短暂放行检测一次出口。手动断网不会自动恢复"
        gm.addItem(.separator())
        header(Guard.lockActive ? "触发条件（锁定出口时不生效）" : "触发条件")
        toggle("机房 IP", "hosting", Guard.blockHosting, indent: 1)
        toggle("被标记为代理 / VPN 的 IP", "proxyFlag", Guard.blockProxyFlag, indent: 1)
        toggle("类型未知的 IP", "unknown", Guard.blockUnknown, indent: 1)

        let regions = Guard.regions
        let regionItem = NSMenuItem(title: "危险地区（\(regions.isEmpty ? "无" : regions.joined(separator: ", "))）",
                                    action: nil, keyEquivalent: "")
        regionItem.indentationLevel = 1
        let rm = NSMenu()
        var listed = Guard.presetRegions
        for code in regions where !listed.contains(where: { $0.code == code }) {
            listed.append((code, Lookup.countryName(code: code, fallback: code)))
        }
        for r in listed {
            let it = NSMenuItem(title: "\(flagEmoji(r.code))  \(r.name)  \(r.code)",
                                action: #selector(toggleRegion(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = r.code
            it.state = regions.contains(r.code) ? .on : .off
            rm.addItem(it)
        }
        rm.addItem(.separator())
        let custom = NSMenuItem(title: "自定义国家 / 地区代码…", action: #selector(editRegions), keyEquivalent: "")
        custom.target = self
        rm.addItem(custom)
        regionItem.submenu = rm
        gm.addItem(regionItem)
        toggle("危险地区也按运营商注册地判断", "asnCountry", Guard.checkASNCountry, indent: 1)
        gm.items.last?.toolTip = "运营商（ASN）注册在危险地区也断网，例如地址在泰国、运营商注册在缅甸"

        // 可信出口：列表里的网络不会触发断网；锁定后列表以外的一律断网
        gm.addItem(.separator())
        header("可信出口")
        toggle("锁定：只允许可信出口", "lock", Guard.lockEnabled)
        gm.items.last?.toolTip = "出口变成可信列表以外的网络（按 ASN）就断网，不管数据库把它判成什么类型、哪个国家"
        let allowed = Guard.allowedExits.sorted { $0.key < $1.key }
        if allowed.isEmpty {
            let it = NSMenuItem(title: "还没有可信出口", action: nil, keyEquivalent: "")
            it.isEnabled = false
            it.indentationLevel = 1
            gm.addItem(it)
        }
        for (n, name) in allowed {
            let it = NSMenuItem(title: "AS\(n)  \(name)", action: #selector(removeAllowedExit(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = n
            it.indentationLevel = 1
            it.toolTip = "可信：这个网络不会触发断网。点击移除"
            it.image = NSImage(systemSymbolName: "checkmark.seal", accessibilityDescription: nil)
            showImage(it)
            gm.addItem(it)
        }
        if let c = model.current, let n = NetworkCheck.asnNumber(c.asn), !Guard.isAllowed(c) {
            let it = NSMenuItem(title: "信任当前出口（AS\(n) \(NetworkCheck.asnName(c.asn))）",
                                action: #selector(allowCurrentExitFromMenu), keyEquivalent: "")
            it.target = self
            it.indentationLevel = 1
            it.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
            showImage(it)
            gm.addItem(it)
        }

        gm.addItem(.separator())
        if model.blocked {
            let it = item("检测并恢复网络", "checkmark.shield", #selector(probeAndRestore))
            it.isEnabled = model.helperInstalled && !model.probing
            gm.addItem(it)
            let force = item("强制恢复（不检测）", "exclamationmark.shield", #selector(restoreNetwork))
            force.isEnabled = model.helperInstalled && !model.probing
            gm.addItem(force)
        } else {
            let it = item("立即断网", "xmark.shield", #selector(manualBlock))
            it.isEnabled = model.helperInstalled
            gm.addItem(it)
        }

        gm.addItem(.separator())
        header(model.helperInstalled ? "断网组件：已安装" : "断网组件：未安装")
        if model.helperInstalled {
            gm.addItem(item("卸载断网组件…", "trash", #selector(uninstallHelper)))
        } else {
            gm.addItem(item("安装断网组件…", "lock.shield", #selector(installHelperFromMenu)))
        }
        return gm
    }

    @objc private func toggleGuard(_ sender: NSMenuItem) {
        switch sender.representedObject as? String {
        case "enabled": Guard.enabled.toggle()
        case "hosting": Guard.blockHosting.toggle()
        case "proxyFlag": Guard.blockProxyFlag.toggle()
        case "unknown": Guard.blockUnknown.toggle()
        case "asnCountry": Guard.checkASNCountry.toggle()
        case "autoRecover":
            Guard.autoRecover.toggle()
            autoProbeAttempt = 0
            scheduleAutoProbe()
            resizeCard()
            return
        case "lock":
            if !Guard.lockEnabled && Guard.allowedExits.isEmpty {
                // 第一次打开时自动把当前出口加进去，否则会立刻断网
                guard let c = model.current, Guard.allow(c) else {
                    alert("暂时无法锁定出口", "还没有检测到当前出口所在的网络（ASN）。等出口检测完成后再试。")
                    return
                }
                notify("🔒 已锁定出口", "只允许 \(NetworkCheck.asnName(c.asn))，出口变成其他网络会立即断网。")
            }
            Guard.lockEnabled.toggle()
        default: return
        }
        if let c = model.current { checkGuard(c) }
        syncGuard()
    }

    @objc private func allowCurrentExitFromMenu() { allowCurrentExit() }

    /// 把当前出口所在的网络加进可信列表；如果正是它导致了断网，顺便恢复
    private func allowCurrentExit() {
        guard let c = model.current, Guard.allow(c) else {
            alert("无法信任这个出口", "没有拿到这个出口所在的网络（ASN）。")
            return
        }
        syncGuard()
        if model.blocked, model.blockedIP == c.ip, Guard.dangerReason(c) == nil {
            restoreNetwork()
        } else {
            checkGuard(c)
        }
    }

    @objc private func removeAllowedExit(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? String, let name = Guard.allowedExits[n] else { return }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "从可信出口移除 AS\(n)？"
        a.informativeText = "\(name)\n移除后，这个网络会重新按断网条件检查\(Guard.lockEnabled ? "；锁定状态下会直接断网" : "")。"
        a.addButton(withTitle: "移除")
        a.addButton(withTitle: "取消")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var m = Guard.allowedExits
        m[n] = nil
        Guard.allowedExits = m
        if let c = model.current { checkGuard(c) }
        syncGuard()
    }

    @objc private func toggleRegion(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        var r = Guard.regions
        if let i = r.firstIndex(of: code) { r.remove(at: i) } else { r.append(code) }
        Guard.regions = r
        if let c = model.current { checkGuard(c) }
        syncGuard()
    }

    @objc private func editRegions() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "危险地区"
        a.informativeText = "填写两位国家 / 地区代码，用逗号或空格分隔，例如：CN, HK, RU\n出口 IP 位于这些地区时会自动断网。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = Guard.regions.joined(separator: ", ")
        a.accessoryView = field
        a.addButton(withTitle: "保存")
        a.addButton(withTitle: "取消")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let codes = field.stringValue.uppercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count == 2 }
        var unique: [String] = []
        for c in codes where !unique.contains(c) { unique.append(c) }
        Guard.regions = unique
        if let c = model.current { checkGuard(c) }
        syncGuard()
    }

    // MARK: WebRTC

    private func rebuildWebRTCMenu() {
        let mode = model.webrtcMode
        webrtcItem.title = "WebRTC：\(mode.title)"
        webrtcItem.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil)

        let wm = webrtcMenu
        wm.removeAllItems()
        wm.autoenablesItems = false
        let status = NSMenuItem(title: webrtcCheckText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        wm.addItem(status)
        wm.addItem(.separator())
        for m in WebRTCMode.allCases {
            let it = NSMenuItem(title: m.title, action: #selector(setWebRTCMode(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = m.rawValue
            it.state = m == mode ? .on : .off
            it.image = NSImage(systemSymbolName: m.symbol, accessibilityDescription: nil)
            showImage(it)
            if #available(macOS 14.4, *) { it.subtitle = m.explanation } else { it.toolTip = m.explanation }
            wm.addItem(it)
        }
        wm.addItem(.separator())
        let again = item("重新检测", "arrow.clockwise", #selector(recheckWebRTC))
        again.isEnabled = model.current != nil && !model.blocked && model.webrtcCheck != .checking
        wm.addItem(again)
    }

    private var webrtcCheckText: String {
        switch model.webrtcCheck {
        case nil: return "网页通过 WebRTC 能看到的 IP：未检测"
        case .checking?: return "正在检测网页通过 WebRTC 能看到的 IP…"
        case .matches(let ip)?: return "网页通过 WebRTC 看到 \(ip)，与出口一致"
        case .leaks(let ip)?: return "⚠️ 网页通过 WebRTC 能看到 \(ip)，与出口不一致"
        case .hidden?: return "网页通过 WebRTC 拿不到公网 IP"
        }
    }

    @objc private func setWebRTCMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = WebRTCMode(rawValue: raw) else { return }
        // 拦截需要组件里的 WebRTC 规则；没装或是旧版本组件就先安装（会弹一次管理员授权）
        if m != .allow && (!model.helperInstalled || !KillSwitch.helperUpToDate()) {
            installHelper(auto: false)
            guard model.helperInstalled, KillSwitch.helperUpToDate() else { return }
        }
        WebRTC.mode = m
        model.webrtcMode = m
        syncWebRTCRules(recheck: true)
    }

    @objc private func recheckWebRTC() {
        webrtcCheckedAt = nil
        if let ip = model.current?.ip { checkWebRTCIfNeeded(ip) }
    }

    /// 让防火墙规则和用户选择的模式一致（重启后规则会失效，所以启动时也要调用）
    private func syncWebRTCRules(recheck: Bool = false) {
        let want = WebRTC.mode
        Task { @MainActor in
            let ok = await Self.background { () -> Bool in
                // 允许模式下组件没装或是旧版本都没关系，本来就没有规则
                if want == .allow && WebRTC.status() == nil { return true }
                // 跟随出口模式每次都重新加载，把新出现的网卡也加进规则
                if want != .bind && WebRTC.status() == want { return true }
                return WebRTC.apply(want)
            }
            self.debugLog("[webrtc] 应用规则 \(want.rawValue)：\(ok ? "成功" : "失败")")
            if !ok && recheck {
                self.alert("WebRTC 设置失败", "无法调用网络组件。可以在「设置 → 安全防护」里卸载后重新安装。")
            }
            if recheck { self.recheckWebRTC() }
        }
    }

    /// 出口 IP 变了、线路变了或者距离上次检测超过 5 分钟时，重新检测 WebRTC 能看到的 IP
    private func checkWebRTCIfNeeded(_ exitIP: String) {
        if exitIP == webrtcCheckedIP, let t = webrtcCheckedAt, Date().timeIntervalSince(t) < 300 { return }
        webrtcCheckedIP = exitIP
        webrtcCheckedAt = Date()
        webrtcCheckSeq += 1
        let seq = webrtcCheckSeq
        model.webrtcCheck = .checking
        Task { @MainActor in
            let r = await WebRTC.check(exitIP: exitIP)
            guard seq == self.webrtcCheckSeq else { return }
            self.model.webrtcCheck = r
            self.debugLog("[webrtc] 模式 \(self.model.webrtcMode.rawValue)，检测结果 \(r)")
            if case .leaks(let ip) = r, self.webrtcWarnedIP != ip {
                self.webrtcWarnedIP = ip
                self.notify("⚠️ WebRTC 会暴露另一个 IP",
                            "网页能通过 WebRTC 看到 \(ip)，出口是 \(exitIP)。可在 NetBar 菜单「WebRTC」里选「跟随出口 IP」。")
            }
            self.resizeCard()
        }
    }

    // MARK: 菜单动作

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @objc private func copyIP() {
        if let ip = model.current?.ip { copy(ip) }
    }

    @objc private func setInterval(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        Prefs.interval = v
        restartTimer()
    }

    @objc private func togglePref(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Prefs.d.set(!Prefs.d.bool(forKey: key), forKey: key)
        updateTitle()
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let a = NSAlert()
            a.messageText = "设置开机启动失败"
            a.informativeText = "\(error.localizedDescription)\n\n建议先把 NetBar.app 拖到「应用程序」文件夹再开启。"
            a.runModal()
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // 只在菜单栏显示，不占 Dock
    app.run()
}
