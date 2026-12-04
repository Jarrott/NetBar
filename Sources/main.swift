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
    private let pathMonitor = NWPathMonitor()
    private var dynStore: SCDynamicStore?
    private var pendingRefresh: DispatchWorkItem?
    private var requestSeq = 0

    private var cardHost: NSHostingView<CardView>!
    private var refreshItem: NSMenuItem!
    private var copyItem: NSMenuItem!
    private var settingsMenu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            b.imagePosition = .imageRight
            b.imageHugsTitle = true
        }
        buildMenu()
        updateTitle()

        startPathMonitor()
        startProxyWatcher()
        restartTimer()
        refresh()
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
        if !ok {
            updateTitle()
        } else if changed || model.current != nil {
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

    private func scheduleRefresh(after delay: TimeInterval) {
        pendingRefresh?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        pendingRefresh = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    // MARK: 刷新

    @objc private func refresh() {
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
        case .failure(let err):
            model.lastError = err.localizedDescription
        }
        updateTitle()
        resizeCard()
        if let dir = ProcessInfo.processInfo.environment["NETBAR_SNAPSHOT"] { snapshot(to: dir) }
    }

    /// 调试用：把下拉卡片和菜单栏徽章渲染成 PNG（浅色 + 深色）
    private func snapshot(to dir: String) {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let card = CardView(model: model) { _ in }
                .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.96))
                .environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: card)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(dir)/card-\(name).png"))
            }
        }
        if let b = statusItem.button, let img = b.image {
            let title = b.title as NSString
            let font = b.font ?? .systemFont(ofSize: 13)
            for (name, bg, fg) in [("light", NSColor(white: 0.93, alpha: 1), NSColor.black),
                                   ("dark", NSColor(white: 0.12, alpha: 1), NSColor.white)] {
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: fg]
                let ts = title.size(withAttributes: attrs)
                let size = NSSize(width: ts.width + img.size.width + 24, height: 24)
                let out = NSImage(size: size, flipped: false) { r in
                    bg.setFill(); r.fill()
                    title.draw(at: NSPoint(x: 10, y: (24 - ts.height) / 2), withAttributes: attrs)
                    img.draw(in: NSRect(x: 10 + ts.width, y: (24 - img.size.height) / 2,
                                        width: img.size.width, height: img.size.height))
                    return true
                }
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 3),
                                           pixelsHigh: Int(size.height * 3), bitsPerSample: 8,
                                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                out.draw(in: NSRect(origin: .zero, size: size))
                NSGraphicsContext.restoreGraphicsState()
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(dir)/bar-\(name).png"))
            }
        }
    }

    private func notifyChange(from old: IPInfo, to new: IPInfo) {
        // 不依赖通知权限：用 osascript 弹系统通知
        let msg = "\(old.country)-\(old.kind.rawValue) → \(new.country)-\(new.kind.rawValue)  \(new.ip)"
            .replacingOccurrences(of: "\"", with: "'")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "display notification \"\(msg)\" with title \"出口 IP 已变化\""]
        try? p.run()
    }

    // MARK: 菜单栏标题

    private func updateTitle() {
        guard let button = statusItem.button else { return }
        var text = ""
        var image: NSImage?

        if !model.online {
            text = "无网络"
            image = StatusBadge.symbol("wifi.slash")
        } else if let c = model.current {
            if Prefs.showFlag { text = flagEmoji(c.countryCode) + " " }
            text += c.country
            if Prefs.showCity, !c.city.isEmpty, c.city != c.country { text += "·" + c.city }
            if Prefs.showIP { text += "  " + c.ip }
            if model.lastError != nil { text = "⚠︎ " + text }   // 仍显示上一次成功的结果
            image = StatusBadge.image(text: c.kind.rawValue, color: c.kind.color)
        } else if model.lastError != nil {
            text = "检测失败"
            image = StatusBadge.symbol("exclamationmark.triangle")
        } else {
            text = "检测中"
            image = StatusBadge.symbol("globe")
        }

        button.title = text.isEmpty ? "" : text + " "
        button.image = image
        button.toolTip = model.current.map { "\($0.ip)\n\($0.isp)\n\($0.asn)" }
        if ProcessInfo.processInfo.environment["NETBAR_DEBUG"] != nil {
            print("[title] \(text) [\(model.current?.kind.rawValue ?? "-")]"); fflush(stdout)
        }
    }

    // MARK: 菜单

    private func buildMenu() {
        let m = NSMenu()
        m.delegate = self
        m.autoenablesItems = false

        cardHost = NSHostingView(rootView: CardView(model: model) { [weak self] s in self?.copy(s) })
        let cardItem = NSMenuItem()
        cardItem.view = cardHost
        m.addItem(cardItem)
        resizeCard()

        m.addItem(.separator())
        refreshItem = item("立即刷新", "arrow.clockwise", #selector(refresh), key: "r")
        m.addItem(refreshItem)
        copyItem = item("复制出口 IP", "doc.on.doc", #selector(copyIP), key: "c")
        m.addItem(copyItem)

        m.addItem(.separator())
        let settings = item("设置", "gearshape", nil)
        settings.submenu = settingsMenu
        m.addItem(settings)
        m.addItem(item("退出 NetBar", "power", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))

        statusItem.menu = m
    }

    private func item(_ title: String, _ symbol: String, _ action: Selector?, key: String = "",
                      target: AnyObject? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = target ?? self
        it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return it
    }

    private func resizeCard() {
        guard let h = cardHost else { return }
        h.layoutSubtreeIfNeeded()
        h.frame = NSRect(origin: .zero, size: h.fittingSize)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        resizeCard()
        refreshItem.isEnabled = model.online
        copyItem.isEnabled = model.current != nil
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
        let notify = NSMenuItem(title: "IP 变化时通知", action: #selector(togglePref(_:)), keyEquivalent: "")
        notify.target = self
        notify.representedObject = "notifyOnChange"
        notify.state = Prefs.notifyOnChange ? .on : .off
        sm.addItem(notify)
        let login = NSMenuItem(title: "开机启动", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        sm.addItem(login)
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
