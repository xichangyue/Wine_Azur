import AppKit
import CryptoKit
import Darwin

private let manager = FileManager.default
private let markerName = ".azur-promilia-installer-v1"
private let acceptedLaunchModes = ["Launcher", "Diagnose"]
private let installerVersion = "0.2.1-preview"
private let officialInfoURL = URL(string: "https://api-grp.manjuu.com/activity/web/download/info?gameId=35")!
private let officialSiteURL = "https://azurpromilia.manjuu.com/"
private let officialDownloadMinimumBytes: Int64 = 1024 * 1024
private let officialDownloadMaximumBytes: Int64 = 512 * 1024 * 1024

private struct OfficialDownloadInfo: Decodable {
    struct DownloadData: Decodable {
        let nativeLauncherDownloadUrl: String
    }

    let code: Int
    let data: DownloadData?
}

func officialInfoRequest(now: Date = Date()) -> URLRequest {
    let timestamp = String(Int64(ceil(now.timeIntervalSince1970 * 1000)))
    let digest = Insecure.MD5.hash(data: Data((timestamp + "gameId=35").utf8))
    let sign = digest.map { String(format: "%02x", $0) }.joined()
    var request = URLRequest(url: officialInfoURL, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 20)
    request.httpMethod = "GET"
    request.setValue("350010", forHTTPHeaderField: "grp-app-id")
    request.setValue("C000", forHTTPHeaderField: "grp-channel-code")
    request.setValue("SC000", forHTTPHeaderField: "grp-sub-channel-code")
    request.setValue("", forHTTPHeaderField: "device-id")
    request.setValue(timestamp, forHTTPHeaderField: "timestamp")
    request.setValue(sign, forHTTPHeaderField: "sign")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue(officialSiteURL, forHTTPHeaderField: "Origin")
    request.setValue(officialSiteURL, forHTTPHeaderField: "Referer")
    request.setValue("Wine_Azur/\(installerVersion)", forHTTPHeaderField: "User-Agent")
    return request
}

func validatedOfficialLauncherURL(_ url: URL) throws -> URL {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          components.scheme?.lowercased() == "https",
          components.host?.lowercased() == "syncstation.manjuu.com",
          components.port == nil, components.user == nil, components.password == nil,
          components.query == nil, components.fragment == nil else {
        throw failure("官方接口返回了不受信任的下载地址。")
    }
    let pattern = #"^/azurpromilia/launcher/c000/[A-Za-z0-9_-]+/AzurPromilia_manjuu_installer_[0-9]+(?:\.[0-9]+){1,3}_35_SC000_[0-9]+\.exe$"#
    guard components.percentEncodedPath.range(of: pattern, options: .regularExpression) != nil else {
        throw failure("官方接口返回的 Windows 启动器路径不符合预期。")
    }
    return url
}

func decodeOfficialLauncherURL(_ data: Data) throws -> URL {
    let response: OfficialDownloadInfo
    do {
        response = try JSONDecoder().decode(OfficialDownloadInfo.self, from: data)
    } catch {
        throw failure("无法解析官网返回的下载信息。")
    }
    guard response.code == 0,
          let text = response.data?.nativeLauncherDownloadUrl,
          let url = URL(string: text) else {
        throw failure("官网暂未提供可用的 Windows 启动器下载地址。")
    }
    return try validatedOfficialLauncherURL(url)
}

final class OfficialLauncherDownloader: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate {
    typealias ProgressHandler = (_ downloaded: Int64, _ total: Int64) -> Void
    typealias CompletionHandler = (Result<URL, Error>) -> Void

    private let progressHandler: ProgressHandler
    private var completionHandler: CompletionHandler?
    private var session: URLSession?
    private var task: URLSessionTask?
    private var temporaryDirectory: URL?
    private let finishLock = NSLock()
    private var didFinish = false
    private var lastReportedBytes: Int64 = 0

    init(progress: @escaping ProgressHandler, completion: @escaping CompletionHandler) {
        progressHandler = progress
        completionHandler = completion
        super.init()
    }

    func start() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60 * 60
        let queue = OperationQueue()
        queue.name = "io.wineazur.official-download"
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        let metadata = session.dataTask(with: officialInfoRequest()) { [weak self] data, response, error in
            guard let self else { return }
            do {
                if let error { throw error }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw failure("获取官网下载信息失败。")
                }
                guard let data, data.count <= 1024 * 1024 else {
                    throw failure("官网返回的下载信息无效。")
                }
                try self.beginDownload(from: decodeOfficialLauncherURL(data))
            } catch {
                self.finish(.failure(error))
            }
        }
        metadata.taskDescription = "metadata"
        task = metadata
        metadata.resume()
    }

    func cancel() {
        task?.cancel()
        finish(.failure(failure("已取消官方启动器下载。")))
    }

    private func beginDownload(from url: URL) throws {
        let directory = manager.temporaryDirectory
            .appendingPathComponent("WineAzurOfficial-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        temporaryDirectory = directory
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 60)
        request.setValue(officialSiteURL, forHTTPHeaderField: "Referer")
        request.setValue("Wine_Azur/\(installerVersion)", forHTTPHeaderField: "User-Agent")
        let download = session!.downloadTask(with: request)
        download.taskDescription = "launcher"
        task = download
        download.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard task.taskDescription == "launcher", let url = request.url,
              (try? validatedOfficialLauncherURL(url)) != nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten == totalBytesExpectedToWrite ||
                totalBytesWritten - lastReportedBytes >= 1024 * 1024 else { return }
        lastReportedBytes = totalBytesWritten
        progressHandler(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            guard let response = downloadTask.response as? HTTPURLResponse,
                  response.statusCode == 200,
                  let finalURL = response.url,
                  (try? validatedOfficialLauncherURL(finalURL)) != nil else {
                throw failure("官方启动器下载失败或发生了不受信任的跳转。")
            }
            let values = try location.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            let size = Int64(values.fileSize ?? 0)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  size >= officialDownloadMinimumBytes, size <= officialDownloadMaximumBytes else {
                throw failure("官方启动器文件大小或类型无效。")
            }
            let handle = try FileHandle(forReadingFrom: location)
            let magic = try handle.read(upToCount: 2)
            try handle.close()
            guard magic == Data([0x4d, 0x5a]) else {
                throw failure("官方下载文件不是有效的 Windows EXE。")
            }
            guard let directory = temporaryDirectory else { throw failure("下载临时目录丢失。") }
            let destination = directory.appendingPathComponent(finalURL.lastPathComponent)
            try manager.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        finishLock.lock()
        guard !didFinish else { finishLock.unlock(); return }
        didFinish = true
        let completion = completionHandler
        completionHandler = nil
        finishLock.unlock()
        if case .failure = result, let directory = temporaryDirectory {
            try? manager.removeItem(at: directory)
        }
        session?.finishTasksAndInvalidate()
        session = nil
        completion?(result)
    }
}

func installFailureSummary(log: URL, exitCode: Int32) -> String {
    let data: Data
    do {
        let handle = try FileHandle(forReadingFrom: log)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        let limit: UInt64 = 64 * 1024
        try handle.seek(toOffset: size > limit ? size - limit : 0)
        data = try handle.read(upToCount: Int(limit)) ?? Data()
    } catch {
        return "未能读取安装日志（退出码 \(exitCode)）。请保留下面的日志路径供排查。"
    }
    let lines = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    func relevant(_ line: String) -> Bool {
        !["系统信息：", "安装器版本：", "正在", "安装未完成，原有运行环境已保留或恢复", "安装诊断结束。"]
            .contains(where: line.hasPrefix)
    }
    var selected: [String]
    if let start = lines.lastIndex(where: { $0.hasPrefix("安装失败阶段：") }) {
        let end = lines[(start + 1)...].firstIndex(of: "安装诊断结束。") ?? lines.endIndex
        // Preflight errors are printed just before the diagnostic block;
        // subprocess failures additionally include their own log inside it.
        let preceding = lines[..<start].filter(relevant).suffix(3)
        selected = [lines[start]] + preceding + lines[(start + 1)..<end].filter(relevant)
        if end < lines.endIndex {
            selected += lines[(end + 1)...].filter(relevant).suffix(2)
        }
    } else {
        selected = Array(lines.filter(relevant).suffix(10))
    }
    guard !selected.isEmpty else {
        return "安装过程未写入错误详情（退出码 \(exitCode)）。请保留完整日志供排查。"
    }
    // Keep the failure stage and context, plus the final subprocess output.
    if selected.count > 10 { selected = Array(selected.prefix(5)) + ["…（更多内容见完整日志）"] + selected.suffix(4) }
    return selected.map { $0.count > 160 ? String($0.prefix(160)) + "…" : $0 }.joined(separator: "\n")
}

func cleanEnvironment() -> [String: String] {
    var environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(),
                       "TMPDIR": NSTemporaryDirectory(), "LANG": "zh_CN.UTF-8"]
    if let user = ProcessInfo.processInfo.environment["USER"] {
        environment["USER"] = user
        environment["LOGNAME"] = user
    }
    return environment
}

func failure(_ detail: String) -> NSError {
    NSError(domain: "WineAzur", code: 1, userInfo: [NSLocalizedDescriptionKey: detail])
}

func alert(_ title: String, _ detail: String) {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = detail
    a.addButton(withTitle: "好")
    NSApp.activate(ignoringOtherApps: true)
    a.runModal()
}

func process(_ script: String, _ arguments: [String]) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [script] + arguments
    p.environment = cleanEnvironment()
    p.standardInput = FileHandle.nullDevice
    return p
}

// The shell entry points and older installed apps share this advisory lock.
// Only setup.sh creates the installation directory, after validating the target.
func acquire(_ root: String) throws -> Int32 {
    var directory = stat()
    guard lstat(root, &directory) == 0,
          (directory.st_mode & S_IFMT) == S_IFDIR else {
        throw failure("安装目录不存在或是符号链接。请先连接外置磁盘，或选择正确的安装目录。")
    }
    let fd = open(root + "/.azur-promilia-session.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
    guard fd >= 0 else { throw failure("无法打开运行锁，请检查安装目录权限；运行锁不能是符号链接。") }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
        close(fd)
        throw failure("运行锁不是普通文件，请检查安装目录。")
    }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        close(fd)
        throw failure("当前有安装、游戏或更新任务，请先正常退出后重试。")
    }
    return fd
}

func runWithLock(_ arguments: [String]) -> Int32 {
    guard arguments.count >= 4 else {
        fputs("用法：AzurPromiliaInstaller --with-lock ROOT SCRIPT [ARGS...]\n", stderr)
        return 2
    }
    do {
        let fd = try acquire(arguments[2])
        defer { close(fd) }
        let p = process(arguments[3], Array(arguments.dropFirst(4)))
        p.environment?["AZUR_PROMILIA_LOCK_HELD"] = "1"
        try p.run()
        p.waitUntilExit()
        return p.terminationReason == .uncaughtSignal ? 128 + p.terminationStatus : p.terminationStatus
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        return 1
    }
}

func isManaged(_ root: URL) -> Bool {
    manager.fileExists(atPath: root.appendingPathComponent(markerName).path)
}

func launcherResourcesAvailable(_ root: URL, version: String) -> Bool {
    let directory = root.appendingPathComponent("Launcher/AzurPromilia/\(version)", isDirectory: true)
    let required = [
        ("launcher.exe", 1024 * 1024),
        ("icudtl.dat", 1024 * 1024),
        ("resources.pak", 1),
        ("chrome_100_percent.pak", 1),
        ("chrome_200_percent.pak", 1),
        ("snapshot_blob.bin", 1),
        ("v8_context_snapshot.bin", 1),
        ("locales/zh-CN.pak", 1),
        ("locales/en-US.pak", 1),
        ("resources/app.asar", 1),
        ("res/app_config.dat", 1),
    ]
    return required.allSatisfy { item in
        let (relative, minimumSize) = item
        let file = directory.appendingPathComponent(relative)
        guard let values = try? file.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true &&
            manager.isReadableFile(atPath: file.path) && (values.fileSize ?? 0) >= minimumSize
    }
}

func hasOfficialLauncher(_ root: URL) -> Bool {
    let versionFile = root.appendingPathComponent("Launcher/.official-version")
    guard let version = try? String(contentsOf: versionFile, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
          !version.isEmpty,
          version.range(of: "^[0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil else {
        return false
    }
    return launcherResourcesAvailable(root, version: version)
}

func installRoot(bundle: Bundle = .main) throws -> URL {
    // The app travels inside ROOT/Apps. Prefer its current location over the
    // original InstallRoot, which can change when a drive is remounted or moved.
    let apps = bundle.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent()
    if apps.lastPathComponent == "Apps" {
        let relativeRoot = apps.deletingLastPathComponent()
        if isManaged(relativeRoot) {
            guard manager.fileExists(atPath: relativeRoot.appendingPathComponent("run.sh").path) else {
                throw failure("此安装目录缺少运行入口。请重新打开安装器，选择同一目录进行修复；游戏与本次采用的用户环境会保留。")
            }
            return relativeRoot
        }
    }
    if let original = bundle.object(forInfoDictionaryKey: "InstallRoot") as? String {
        let root = URL(fileURLWithPath: original).standardizedFileURL
        if isManaged(root), manager.fileExists(atPath: root.appendingPathComponent("run.sh").path) {
            return root
        }
    }
    throw failure("找不到此应用的安装目录。若安装在外置磁盘，请先连接磁盘，再从安装目录的 Apps/蓝色星原.app 打开。整体移动安装目录后也可从该入口启动，或运行安装器恢复桌面入口。")
}

func expandedPath(_ text: String) -> String {
    (text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
}

func aliasTarget(_ file: URL) -> URL? {
    if let symlink = try? manager.destinationOfSymbolicLink(atPath: file.path) {
        return URL(fileURLWithPath: symlink, relativeTo: file.deletingLastPathComponent()).standardizedFileURL
    }
    guard let data = try? URL.bookmarkData(withContentsOf: file) else { return nil }
    var stale = false
    return try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                    relativeTo: nil, bookmarkDataIsStale: &stale)
}

func createDesktopEntry(root: URL) throws -> [String] {
    let desktop = try manager.url(for: .desktopDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
    let application = root.appendingPathComponent("Apps/蓝色星原.app")
    guard manager.fileExists(atPath: application.path) else {
        throw failure("安装目录中缺少 Apps/蓝色星原.app。")
    }
    let bookmark = try application.bookmarkData(options: [.suitableForBookmarkFile], includingResourceValuesForKeys: nil, relativeTo: nil)
    let link = desktop.appendingPathComponent("蓝色星原.app")
    if manager.fileExists(atPath: link.path) || (try? manager.destinationOfSymbolicLink(atPath: link.path)) != nil {
        guard let target = aliasTarget(link), target.standardizedFileURL == application.standardizedFileURL else {
            return ["桌面已有其他同名入口，未覆盖。请使用安装目录 Apps/蓝色星原.app。"]
        }
        try manager.removeItem(at: link)
    }
    try URL.writeBookmarkData(bookmark, to: link)
    return []
}

final class Installer: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
    var window: NSWindow!
    let exe = NSTextField(string: "")
    let destination = NSTextField(string: NSHomeDirectory() + "/Games/Wine Azur Promilia")
    let desktop = NSButton(checkboxWithTitle: "在桌面创建“蓝色星原”入口", target: nil, action: nil)
    let destinationNote = NSTextField(wrappingLabelWithString: "")
    let sourceNote = NSTextField(wrappingLabelWithString: "")
    let status = NSTextField(wrappingLabelWithString: "准备就绪。请确认安装目录后继续。")
    let progress = NSProgressIndicator()
    let start = NSButton(title: "安装环境", target: nil, action: nil)
    let revealLog = NSButton(title: "查看日志", target: nil, action: nil)
    var controls: [NSControl] = []
    var busy = false
    var worker: Process?
    var officialDownloader: OfficialLauncherDownloader?
    var downloadedInstaller: URL?
    var lastLog: URL?

    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出安装器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 660),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "蓝色星原 · Mac 安装器"
        window.delegate = self
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        func label(_ text: String, bold: Bool = false, secondary: Bool = false) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: text)
            field.font = bold ? .systemFont(ofSize: 14, weight: .semibold) : .systemFont(ofSize: 12)
            if secondary { field.textColor = .secondaryLabelColor }
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            return field
        }
        let title = label("安装或更新蓝色星原运行环境", bold: true)
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        _ = label("独立 Wine、前缀、锁与缓存；不会使用或清理终末地环境。游戏通过官方启动器下载、更新和启动。", secondary: true)
        stack.setCustomSpacing(22, after: stack.arrangedSubviews.last!)

        _ = label("1. 安装目录", bold: true)
        destination.placeholderString = "完整路径，例如 /Volumes/游戏硬盘/蓝色星原"
        destination.delegate = self
        let folder = NSButton(title: "选择目录…", target: self, action: #selector(pickFolder))
        pathRow(destination, button: folder, in: stack)
        destinationNote.font = .systemFont(ofSize: 12)
        destinationNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(destinationNote)
        destinationNote.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        _ = label("这里就是最终安装目录，不会再追加子目录。外置磁盘请使用 APFS 或 Mac OS 扩展格式。", secondary: true)
        stack.setCustomSpacing(20, after: stack.arrangedSubviews.last!)

        _ = label("2. 官方 Windows 启动器安装包", bold: true)
        exe.placeholderString = "留空则自动从官网下载当前 Windows 版本"
        let choose = NSButton(title: "选择本地 EXE…", target: self, action: #selector(pickEXE))
        pathRow(exe, button: choose, in: stack)
        sourceNote.font = .systemFont(ofSize: 12)
        sourceNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(sourceNote)
        sourceNote.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        stack.setCustomSpacing(20, after: sourceNote)

        desktop.state = .on
        stack.addArrangedSubview(desktop)
        _ = label("完成后在官方启动器下载、更新并启动游戏；固定使用已验证的 Direct3D 11 / DXMT / Metal 运行环境。", secondary: true)
        _ = label("需要 Apple Silicon、macOS 26 或更新版本、Rosetta 2。安装器不会代你接受官方协议。", secondary: true)
        stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)

        start.target = self
        start.action = #selector(install)
        start.bezelStyle = .rounded
        start.keyEquivalent = "\r"
        revealLog.target = self
        revealLog.action = #selector(showLog)
        revealLog.isHidden = true
        let actions = NSStackView(views: [start, revealLog])
        actions.orientation = .horizontal
        actions.spacing = 12
        stack.addArrangedSubview(actions)
        progress.style = .bar
        progress.isIndeterminate = true
        stack.addArrangedSubview(progress)
        progress.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 3
        stack.addArrangedSubview(status)
        status.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        controls = [choose, folder, exe, destination, desktop, start]
        window.contentView!.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -28),
            stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 26),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: window.contentView!.bottomAnchor, constant: -22)
        ])
        refreshDestination()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func pathRow(_ field: NSTextField, button: NSButton, in stack: NSStackView) {
        let row = NSStackView(views: [field, button])
        row.orientation = .horizontal
        row.spacing = 10
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    func refreshDestination() {
        let root = URL(fileURLWithPath: expandedPath(destination.stringValue))
        if isManaged(root) {
            destinationNote.stringValue = "已识别蓝色星原安装：保留游戏、官方启动器、账号环境与缓存；新环境验证成功后再替换旧运行库。"
            start.title = "更新环境并打开官方启动器"
        } else {
            destinationNote.stringValue = "新安装：请选择空目录或尚未创建的目录。以后更新时选择同一个目录。"
            start.title = "安装环境并打开官方启动器"
        }
        let launcherExists = isManaged(root) && hasOfficialLauncher(root)
        sourceNote.stringValue = launcherExists
            ? "已找到官方启动器，本次更新可留空。如需重装，也可选择本地官方 EXE。"
            : "留空时安装器会直接从官网获取当前 Windows 启动器；也可手动选择已下载的官方 EXE。"
    }

    func controlTextDidChange(_ obj: Notification) { if !busy { refreshDestination() } }

    @objc func pickEXE() {
        let p = NSOpenPanel()
        p.canChooseDirectories = false
        p.canChooseFiles = true
        p.allowsMultipleSelection = false
        p.message = "选择从《蓝色星原：旅谣》官网下载的 Windows 启动器安装包。"
        if p.runModal() == .OK, let u = p.url {
            guard u.pathExtension.lowercased() == "exe" else { alert("文件类型不符", "请选择 Windows EXE 安装包。"); return }
            exe.stringValue = u.path
        }
    }

    @objc func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.allowsMultipleSelection = false
        p.prompt = "使用此目录"
        p.message = "选择最终安装目录。升级请选择原目录；新安装可在这里新建空文件夹。不会自动追加子目录。"
        let current = expandedPath(destination.stringValue)
        if manager.fileExists(atPath: current) { p.directoryURL = URL(fileURLWithPath: current) }
        if p.runModal() == .OK, let u = p.url {
            destination.stringValue = u.path
            refreshDestination()
        }
    }

    @objc func install() {
        guard !busy else { return }
        let root = expandedPath(destination.stringValue)
        guard root.hasPrefix("/"), root != "/", !root.contains("\n"), !root.contains("\r") else {
            alert("安装路径无效", "请提供最终安装目录的完整路径，或使用“选择目录”。")
            return
        }
        let official = expandedPath(exe.stringValue)
        let existingLauncher = isManaged(URL(fileURLWithPath: root)) &&
            hasOfficialLauncher(URL(fileURLWithPath: root))
        if !official.isEmpty && (!official.lowercased().hasSuffix(".exe") || !manager.isReadableFile(atPath: official)) {
            alert("官方安装包不可读取", "请选择 Windows EXE 安装包，或粘贴不带引号的完整路径。已有官方启动器时可以留空。")
            return
        }
        if !existingLauncher && official.isEmpty {
            downloadAndInstall(root: root)
        } else {
            beginInstall(root: root, official: official)
        }
    }

    func downloadAndInstall(root: String) {
        setBusy(true)
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        status.stringValue = "正在向官网查询当前 Windows 启动器……"
        let downloader = OfficialLauncherDownloader(progress: { [weak self] downloaded, total in
            DispatchQueue.main.async {
                guard let self, self.busy else { return }
                if total > 0 {
                    self.progress.stopAnimation(nil)
                    self.progress.isIndeterminate = false
                    self.progress.minValue = 0
                    self.progress.maxValue = Double(total)
                    self.progress.doubleValue = Double(downloaded)
                    let received = ByteCountFormatter.string(fromByteCount: downloaded, countStyle: .file)
                    let expected = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                    self.status.stringValue = "正在从官网下载官方 Windows 启动器……\(received) / \(expected)"
                }
            }
        }, completion: { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.officialDownloader = nil
                switch result {
                case .success(let url):
                    self.downloadedInstaller = url
                    self.status.stringValue = "官方启动器下载完成，正在准备独立 Wine 环境……"
                    self.beginInstall(root: root, official: url.path)
                case .failure(let error):
                    self.progress.stopAnimation(nil)
                    self.progress.isIndeterminate = true
                    self.setBusy(false)
                    self.status.stringValue = "未能下载官方启动器。"
                    alert("官网下载未完成", error.localizedDescription + "\n\n请检查网络后重试，或选择从 Windows 设备取得的官方 EXE 安装包。")
                }
            }
        })
        officialDownloader = downloader
        downloader.start()
    }

    func beginInstall(root: String, official: String) {
        do {
            guard let resources = Bundle.main.resourceURL else { throw failure("安装器资源不完整。") }
            let logDirectory = manager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Logs/Wine Azur Promilia Installer", isDirectory: true)
            try manager.createDirectory(at: logDirectory, withIntermediateDirectories: true)
            let log = logDirectory.appendingPathComponent("installer-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).log")
            guard manager.createFile(atPath: log.path, contents: nil) else { throw failure("无法创建安装日志。") }
            let logHandle = try FileHandle(forWritingTo: log)
            let p = process(resources.appendingPathComponent("setup.sh").path, [resources.path, root, official])
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            let outputLock = NSLock()
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                outputLock.lock()
                defer { outputLock.unlock() }
                let data = h.availableData
                guard !data.isEmpty else { h.readabilityHandler = nil; return }
                logHandle.write(data)
                let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
                guard let last = lines.last else { return }
                DispatchQueue.main.async { self?.status.stringValue = String(last.suffix(240)) }
            }
            p.terminationHandler = { [weak self] task in
                pipe.fileHandleForReading.readabilityHandler = nil
                outputLock.lock()
                logHandle.write(pipe.fileHandleForReading.readDataToEndOfFile())
                try? logHandle.close()
                outputLock.unlock()
                DispatchQueue.main.async {
                    self?.finished(task.terminationStatus, URL(fileURLWithPath: root), log)
                }
            }
            lastLog = log
            revealLog.isHidden = false
            progress.stopAnimation(nil)
            progress.isIndeterminate = true
            setBusy(true)
            status.stringValue = "正在检查安装目录与资源。升级会迁移用户环境，成功后自动清理旧版本；请勿拔出磁盘……"
            worker = p
            try p.run()
        } catch {
            worker = nil
            cleanupDownloadedInstaller()
            setBusy(false)
            status.stringValue = "安装尚未开始。"
            alert("无法开始安装", error.localizedDescription)
        }
    }

    func setBusy(_ value: Bool) {
        busy = value
        controls.forEach { $0.isEnabled = !value }
        if value { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    func finished(_ code: Int32, _ root: URL, _ log: URL) {
        worker = nil
        cleanupDownloadedInstaller()
        setBusy(false)
        refreshDestination()
        guard code == 0 else {
            let summary = installFailureSummary(log: log, exitCode: code)
            status.stringValue = String(summary.split(separator: "\n").first ?? "安装未完成（\(code)）。")
            alert("安装未完成", summary + "\n\n请点击“查看日志”查看完整内容，排除原因后可在同一目录重试。\n\n完整日志：\(log.path)")
            return
        }
        var warnings: [String] = []
        let cleanupLog = root.appendingPathComponent("logs/installer-cleanup.log")
        let cleanup = try? String(contentsOf: cleanupLog, encoding: .utf8)
        let installation = try? String(contentsOf: log, encoding: .utf8)
        if cleanup?.contains("清理提醒：") == true || installation?.contains("清理提醒：") == true {
            warnings.append("部分旧内容已保留或清理未完成。请点击“查看日志”了解详情。")
        } else if cleanup == nil {
            warnings.append("未能读取旧版本清理日志，部分旧文件可能尚未清理。")
        }
        if desktop.state == .on {
            do { warnings += try createDesktopEntry(root: root) }
            catch { warnings.append("桌面入口创建失败：\(error.localizedDescription)") }
        }
        status.stringValue = "环境已就绪。官方启动器负责游戏下载、更新与启动。"
        let detail = "接下来打开官方启动器。首次安装请自行确认协议，并把游戏保留在默认的 C:\\AzurPromilia\\Game。\n\n本版固定使用已验证的 Direct3D 11 / DXMT / Metal 环境；游戏更新后的自动重启也由安装环境处理。\n\n入口保存在：\(root.path)/Apps/蓝色星原.app\n外置磁盘需保持连接。整体搬动安装目录后，可直接打开上述 Apps 内的入口。"
        alert("环境已就绪", detail + (warnings.isEmpty ? "" : "\n\n" + warnings.joined(separator: "\n")))
        NSWorkspace.shared.open(root.appendingPathComponent("Apps/蓝色星原.app"))
    }

    func cleanupDownloadedInstaller() {
        guard let installer = downloadedInstaller else { return }
        downloadedInstaller = nil
        try? manager.removeItem(at: installer.deletingLastPathComponent())
    }

    @objc func showLog() {
        if let log = lastLog { NSWorkspace.shared.activateFileViewerSelecting([log]) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !busy }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { busy ? .terminateCancel : .terminateNow }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// Locking is a non-UI command, so setup/run can use it without creating an app.
if CommandLine.arguments.dropFirst().first == "--with-lock" {
    exit(runWithLock(CommandLine.arguments))
}

#if INSTALLER_TESTS
if CommandLine.arguments.dropFirst().first == "--validate-official-url" {
    guard CommandLine.arguments.count == 3, let url = URL(string: CommandLine.arguments[2]) else {
        fputs("用法：AzurPromiliaInstaller --validate-official-url URL\n", stderr)
        exit(2)
    }
    do {
        print(try validatedOfficialLauncherURL(url).absoluteString)
        exit(0)
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
    }
}

if CommandLine.arguments.dropFirst().first == "--decode-official-response" {
    guard CommandLine.arguments.count == 3 else {
        fputs("用法：AzurPromiliaInstaller --decode-official-response JSON\n", stderr)
        exit(2)
    }
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        print(try decodeOfficialLauncherURL(data).absoluteString)
        exit(0)
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
    }
}

if CommandLine.arguments.dropFirst().first == "--has-official-launcher" {
    guard CommandLine.arguments.count == 3 else {
        fputs("用法：AzurPromiliaInstaller --has-official-launcher 安装目录\n", stderr)
        exit(2)
    }
    exit(hasOfficialLauncher(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)) ? 0 : 1)
}
#endif

if let mode = Bundle.main.object(forInfoDictionaryKey: "LaunchMode") as? String {
    do {
        guard acceptedLaunchModes.contains(mode) else { throw failure("此快捷方式的启动模式无效，请使用安装器更新入口。") }
        let root = try installRoot()
        if CommandLine.arguments.contains("--check") {
            print("\(mode): \(root.path)")
            exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        var logsInfo = stat()
        if lstat(logs.path, &logsInfo) == 0 {
            guard (logsInfo.st_mode & S_IFMT) == S_IFDIR else {
                throw failure("日志目录不是普通目录或是符号链接，请检查安装目录。")
            }
        } else if errno == ENOENT {
            try manager.createDirectory(at: logs, withIntermediateDirectories: true)
        } else {
            throw failure("无法检查运行日志目录，请检查安装目录权限。")
        }
        let logsFD = open(logs.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard logsFD >= 0 else { throw failure("运行日志目录不能是符号链接，请检查安装目录。") }
        defer { close(logsFD) }
        let logName = mode == "Diagnose" ? "diagnostic-shortcut-\(getpid()).log" : "shortcut.log"
        let log = logs.appendingPathComponent(logName)
        let logAccess = mode == "Diagnose" ? O_RDWR : O_WRONLY
        let logFD = log.lastPathComponent.withCString {
            openat(logsFD, $0, logAccess | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC,
                   S_IRUSR | S_IWUSR)
        }
        guard logFD >= 0 else { throw failure("无法安全写入运行日志；日志文件不能是符号链接。") }
        var logInfo = stat()
        guard fstat(logFD, &logInfo) == 0, (logInfo.st_mode & S_IFMT) == S_IFREG else {
            close(logFD)
            throw failure("运行日志不是普通文件，请检查安装目录。")
        }
        let h = FileHandle(fileDescriptor: logFD, closeOnDealloc: true)
        defer { try? h.close() }
        let script = root.appendingPathComponent(mode == "Diagnose" ? "diagnose.sh" : "run.sh").path
        let p = process(script, mode == "Diagnose" ? [] : ["Launcher"])
        p.standardOutput = h
        p.standardError = h
        try p.run()
        while p.isRunning {
            if let event = app.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.2), inMode: .default, dequeue: true) {
                app.sendEvent(event)
            }
            app.updateWindows()
        }
        if mode == "Diagnose", p.terminationStatus == 0 {
            let output: String
            do {
                try h.synchronize()
                try h.seek(toOffset: 0)
                output = String(decoding: try h.readToEnd() ?? Data(), as: UTF8.self)
            } catch {
                output = ""
            }
            let prefix = "DIAGNOSTIC_ZIP="
            let generatedPath = output.components(separatedBy: .newlines)
                .last { $0.hasPrefix(prefix) }
                .map { String($0.dropFirst(prefix.count)) }
            let generated = generatedPath.map { URL(fileURLWithPath: $0) }
            let values = try? generated?.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if let generated,
               generated.deletingLastPathComponent().standardizedFileURL == logs.standardizedFileURL,
               generated.pathExtension == "zip", generated.lastPathComponent.hasPrefix("support-"),
               values?.isRegularFile == true, values?.isSymbolicLink != true {
                NSWorkspace.shared.activateFileViewerSelecting([generated])
                alert("诊断包已生成", "请将 Finder 中选中的 ZIP 提供给维护者。脚本不读取账号或令牌文件；筛选日志中的常见凭据字段会被遮盖。\n\n\(generated.path)")
            } else {
                alert("诊断包已生成", "脚本已成功结束，但其输出路径未通过校验。请查看安装目录的 logs 文件夹。")
            }
        } else if mode == "Diagnose" {
            alert("诊断包生成失败", "详细原因见日志：\n\(log.path)")
        } else if p.terminationStatus != 0 {
            alert("未能正常启动", "启动脚本已退出（退出码 \(p.terminationStatus)）。只有日志明确提示已有游戏或启动器进程时，才需要先退出；其他情况请按日志原因处理。\n\n详细日志：\n\(log.path)")
        }
    } catch {
        if CommandLine.arguments.contains("--check") {
            fputs(error.localizedDescription + "\n", stderr)
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        alert("无法启动", error.localizedDescription)
    }
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let delegate = Installer()
    app.delegate = delegate
    app.run()
}
