// 应用内升级：从 GitHub Releases 检查新版本，下载、校验后替换自身并重启
import Cocoa
import CryptoKit

struct ReleaseInfo: Sendable {
    let version: String
    let assetURL: URL
    let assetName: String
    let sha256: String?
    let pageURL: URL
}

enum UpdateError: LocalizedError {
    case noAsset, badResponse(Int), checksum, badBundle(String), notWritable(String), translocated, cancelled, unzip

    var errorDescription: String? {
        switch self {
        case .noAsset: return "最新版本里没有找到安装包"
        case .badResponse(let c): return "下载失败（HTTP \(c)）"
        case .checksum: return "安装包校验失败（SHA-256 不一致），已放弃升级"
        case .badBundle(let why): return "安装包不正确：\(why)"
        case .notWritable(let p): return "没能替换 \(p)，请手动下载新版本"
        case .cancelled: return "已取消升级（需要管理员密码才能替换应用）"
        case .translocated:
            return "NetBar 正从系统的隔离位置运行，无法自动升级。请把 NetBar 拖进「应用程序」后重新打开，再升级"
        case .unzip: return "解压安装包失败"
        }
    }
}

enum Updater {
    static let repo = "Jarrott/NetBar"
    static var releasesPage: URL { URL(string: "https://github.com/\(repo)/releases/latest")! }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var autoCheck: Bool {
        get { UserDefaults.standard.object(forKey: "update.autoCheck") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "update.autoCheck") }
    }

    /// 按数字逐段比较版本号，例如 1.10.0 > 1.9.2
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                .split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 300
        cfg.httpAdditionalHeaders = ["User-Agent": "NetBar/\(currentVersion)",
                                     "Accept": "application/vnd.github+json"]
        return URLSession(configuration: cfg)
    }()

    /// 查询最新正式版（不含草稿和预发布）
    static func fetchLatest() async throws -> ReleaseInfo {
        let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        let (data, resp) = try await session.data(from: url)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw UpdateError.badResponse(h.statusCode) }
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = j["tag_name"] as? String else { throw UpdateError.noAsset }
        let assets = j["assets"] as? [[String: Any]] ?? []
        guard let a = assets.first(where: {
                  let n = $0["name"] as? String ?? ""
                  return n.hasPrefix("NetBar") && n.hasSuffix(".zip")
              }),
              let dl = (a["browser_download_url"] as? String).flatMap(URL.init(string:)) else {
            throw UpdateError.noAsset
        }
        let digest = (a["digest"] as? String).flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
        return ReleaseInfo(
            version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
            assetURL: dl,
            assetName: a["name"] as? String ?? "NetBar.zip",
            sha256: digest,
            pageURL: (j["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage)
    }

    /// 下载并校验，返回解压出来的新 NetBar.app
    static func download(_ r: ReleaseInfo) async throws -> URL {
        let (tmp, resp) = try await session.download(from: r.assetURL)
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 { throw UpdateError.badResponse(h.statusCode) }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("NetBarUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            return try verifyAndUnpack(r, download: tmp, in: work)
        } catch {
            try? FileManager.default.removeItem(at: work)   // 失败时不留下临时文件
            throw error
        }
    }

    private static func verifyAndUnpack(_ r: ReleaseInfo, download tmp: URL, in work: URL) throws -> URL {
        let zip = work.appendingPathComponent(r.assetName)
        try FileManager.default.moveItem(at: tmp, to: zip)

        if let expected = r.sha256 {
            let got = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
            guard got == expected.lowercased() else { throw UpdateError.checksum }
        }

        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) == 0 else { throw UpdateError.unzip }
        let app = work.appendingPathComponent("NetBar.app")
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else {
            throw UpdateError.badBundle("缺少 Info.plist")
        }
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else {
            throw UpdateError.badBundle("应用标识不一致")
        }
        guard info["CFBundleShortVersionString"] as? String == r.version else {
            throw UpdateError.badBundle("版本号和发布版本不一致")
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw UpdateError.badBundle("签名校验失败")
        }
        return app
    }

    /// 应用真正所在的位置。
    /// 带「来自互联网」隔离标记的应用，macOS 会从一个只读的临时副本运行（App Translocation），
    /// Bundle.main 指向的是那个副本，替换它没有意义，要找回原来的路径。
    static func originalBundleURL() throws -> URL {
        let url = Bundle.main.bundleURL
        guard url.path.contains("/AppTranslocation/") else { return url }
        typealias CreateOriginal = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let lib = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let sym = dlsym(lib, "SecTranslocateCreateOriginalPathForURL"),
              let original = unsafeBitCast(sym, to: CreateOriginal.self)(url as CFURL, nil)?.takeRetainedValue() as URL?,
              !original.path.contains("/AppTranslocation/") else {
            throw UpdateError.translocated
        }
        return original.standardizedFileURL
    }

    /// 替换应用并重新打开；替换失败会还原旧版本。新版本会去掉隔离标记，重新打开后不会再从临时副本运行。
    /// - 应用所在位置可写：NetBar 退出后，由一个独立的小脚本替换并重新打开。
    /// - 不可写（标准用户账户，或放在需要管理员权限的位置）：弹出系统管理员授权框，
    ///   授权后立即替换（正在运行的 NetBar 不受影响），NetBar 退出后打开新版本。
    static func installAndRelaunch(_ newApp: URL) throws {
        let work = newApp.deletingLastPathComponent()
        do {
            let target = try originalBundleURL()
            let fm = FileManager.default
            if fm.isWritableFile(atPath: target.deletingLastPathComponent().path),
               fm.isWritableFile(atPath: target.path) {
                try runAfterExit(swapScript + "; open \"$target\"", target: target, newApp: newApp, work: work)
            } else {
                try swapAsAdmin(target: target, newApp: newApp, work: work)
                try runAfterExit("open \"$target\"", target: target, newApp: newApp, work: work)
            }
        } catch {
            try? FileManager.default.removeItem(at: work)   // 失败时不留下临时文件
            throw error
        }
    }

    /// 用 $target $new $work 替换应用，失败时还原旧版本
    private static let swapScript = """
        if mv "$target" "$work/NetBar-old.app"; then \
        if mv "$new" "$target"; then xattr -dr com.apple.quarantine "$target" 2>/dev/null; rm -rf "$work"; \
        else mv "$work/NetBar-old.app" "$target"; fi; fi
        """

    /// 启动一个独立的后台脚本：等 NetBar 退出后执行 command
    private static func runAfterExit(_ command: String, target: URL, newApp: URL, work: URL) throws {
        let script = """
        pid="$1"; target="$2"; new="$3"; work="$4"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        \(command)
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "netbar-update",
                       String(ProcessInfo.processInfo.processIdentifier),
                       target.path, newApp.path, work.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// 通过系统管理员授权框立即替换应用
    private static func swapAsAdmin(target: URL, newApp: URL, work: URL) throws {
        func q(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let script = "target=\"$1\"; new=\"$2\"; work=\"$3\"; " + swapScript + "; [ -d \"$target\" ] && [ ! -e \"$new\" ]"
        var cmd = "\"/bin/sh -c \" & quoted form of \(q(script)) & \" netbar-update\""
        for arg in [target.path, newApp.path, work.path] {
            cmd += " & \" \" & quoted form of \(q(arg))"
        }
        let prompt = "NetBar 要升级到新版本，需要管理员权限才能替换 \(target.path)。"
        let source = "do shell script \(cmd) with prompt \(q(prompt)) with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&err)
        if let err {
            if (err[NSAppleScript.errorNumber] as? Int) == -128 { throw UpdateError.cancelled }
            throw UpdateError.notWritable(target.path)
        }
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
