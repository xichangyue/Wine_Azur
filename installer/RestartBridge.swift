import Foundation
import Darwin

private let fileManager = FileManager.default

private struct Configuration {
    let root: URL
    let session: URL
    var prefix: URL { root.appendingPathComponent("State/prefix", isDirectory: true) }
    var gameRoot: URL { root.appendingPathComponent("Game/AzurPromilia_Game", isDirectory: true) }
    var game: URL { gameRoot.appendingPathComponent("AzurPromilia.exe") }
    var wine: URL {
        root.appendingPathComponent("Recovery/runtime/Wine Devel.app/Contents/Resources/wine/bin/wine")
    }
    var stop: URL { session.appendingPathComponent("restart-bridge-stop") }
    var log: URL { session.appendingPathComponent("restart-bridge.jsonl") }
    var programLog: URL { session.appendingPathComponent("run.log") }
}

private struct Payload {
    let parentID: Int
    let executableWindows: String
    let executable: URL
    let arguments: [String]
    let workingDirectoryWindows: String
    let workingDirectory: URL
}

private enum BridgeState: String {
    case waitingCommit = "waiting_commit"
    case waitingGameExit = "waiting_game_exit"
    case restartDelay = "restart_delay"
}

private final class ActiveRequest {
    let directory: URL
    let payload: Payload
    var state: BridgeState
    var deadline: TimeInterval

    init(directory: URL, payload: Payload, state: BridgeState, deadline: TimeInterval) {
        self.directory = directory
        self.payload = payload
        self.state = state
        self.deadline = deadline
    }
}

private final class LogoutTransitionDetector {
    static let quietSeconds: TimeInterval = 30
    static let transitionSeconds: TimeInterval = 300
    static let nullReferenceSeconds: TimeInterval = 5

    private(set) var logoutAt: TimeInterval?
    private var loginVisible = false
    private var nullReferenceAt: TimeInterval?
    private var baseFlowFailedAt: TimeInterval?
    private var staleWorldTimerFailed = false
    var handled = false

    func reset() {
        logoutAt = nil
        loginVisible = false
        nullReferenceAt = nil
        baseFlowFailedAt = nil
        staleWorldTimerFailed = false
        handled = false
    }

    func feed(_ text: String, now: TimeInterval) {
        if let logoutAt, now - logoutAt > Self.transitionSeconds { reset() }
        for line in text.components(separatedBy: .newlines) {
            if line.contains("Lens.Gameplay.Login.LoginManager:DealLogout()") {
                if logoutAt == nil { logoutAt = now }
                continue
            }
            guard logoutAt != nil else { continue }
            if line.contains("page=pagePlatformLogin, active=True") {
                loginVisible = true
            } else if line.contains("Azur.Gameplay.Flows.BaseFlow:Complete()") {
                reset()
            } else if line.contains("NullReferenceException: Object reference not set") {
                nullReferenceAt = now
            } else if line.contains("at Azur.Gameplay.Flows.BaseFlow.Start ") {
                if loginVisible, let nullReferenceAt,
                   now - nullReferenceAt <= Self.nullReferenceSeconds {
                    baseFlowFailedAt = now
                }
            } else if line.contains("Timer name : TaskActiveNpcRangeCheckRetry"),
                      baseFlowFailedAt != nil {
                staleWorldTimerFailed = true
            }
        }
    }

    func shouldRecover(lastActivity: TimeInterval, now: TimeInterval) -> Bool {
        guard !handled, staleWorldTimerFailed, let failedAt = baseFlowFailedAt else { return false }
        return now - failedAt >= Self.quietSeconds && now - lastActivity >= Self.quietSeconds
    }
}

private struct FileIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
}

private enum BridgeError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw BridgeError.message(message) }
}

private func canonical(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
}

private func isPhysicalDirectory(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
}

private func isPhysicalFile(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
}

private func touch(_ url: URL) throws {
    let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,
                  S_IRUSR | S_IWUSR)
    if fd >= 0 {
        close(fd)
    } else if errno != EEXIST {
        throw BridgeError.message("无法写入重启握手标记：\(url.lastPathComponent)")
    }
}

private func decodeBase64(_ value: String) throws -> String {
    guard let data = Data(base64Encoded: value),
          let decoded = String(data: data, encoding: .utf8) else {
        throw BridgeError.message("重启请求包含无效的 Base64 或 UTF-8。")
    }
    return decoded
}

// Windows CRT command-line rules, matching the game's PowerShell bridge.
private func splitWindowsCommandLine(_ command: String) -> [String] {
    let chars = Array(command)
    var arguments: [String] = []
    var index = 0
    while index < chars.count {
        while index < chars.count && (chars[index] == " " || chars[index] == "\t") { index += 1 }
        if index == chars.count { break }
        var argument = ""
        var quoted = false
        while index < chars.count {
            if (chars[index] == " " || chars[index] == "\t") && !quoted { break }
            if chars[index] == "\\" {
                let start = index
                while index < chars.count && chars[index] == "\\" { index += 1 }
                let slashCount = index - start
                if index < chars.count && chars[index] == "\"" {
                    argument += String(repeating: "\\", count: slashCount / 2)
                    if slashCount % 2 == 1 {
                        argument.append("\"")
                        index += 1
                    } else if quoted && index + 1 < chars.count && chars[index + 1] == "\"" {
                        argument.append("\"")
                        index += 2
                    } else {
                        quoted.toggle()
                        index += 1
                    }
                } else {
                    argument += String(repeating: "\\", count: slashCount)
                }
                continue
            }
            if chars[index] == "\"" {
                if quoted && index + 1 < chars.count && chars[index + 1] == "\"" {
                    argument.append("\"")
                    index += 2
                } else {
                    quoted.toggle()
                    index += 1
                }
                continue
            }
            argument.append(chars[index])
            index += 1
        }
        arguments.append(argument)
        while index < chars.count && (chars[index] == " " || chars[index] == "\t") { index += 1 }
    }
    return arguments
}

private func localPath(for windowsPath: String, config: Configuration) throws -> URL {
    let expression = try NSRegularExpression(pattern: "^([A-Za-z]):[\\\\\\\\/](.*)$")
    let range = NSRange(windowsPath.startIndex..<windowsPath.endIndex, in: windowsPath)
    guard let match = expression.firstMatch(in: windowsPath, range: range),
          let driveRange = Range(match.range(at: 1), in: windowsPath),
          let tailRange = Range(match.range(at: 2), in: windowsPath) else {
        throw BridgeError.message("重启请求中的程序路径不是绝对 Windows 路径。")
    }
    let drive = String(windowsPath[driveRange]).lowercased()
    let parts = String(windowsPath[tailRange])
        .split(whereSeparator: { $0 == "\\" || $0 == "/" })
        .map(String.init).filter { !$0.isEmpty && $0 != "." }
    try require(!parts.contains(".."), "重启请求中的程序路径包含上级目录。")
    let base: URL
    switch drive {
    case "c": base = config.prefix.appendingPathComponent("drive_c", isDirectory: true)
    case "z": base = URL(fileURLWithPath: "/", isDirectory: true)
    default: throw BridgeError.message("重启请求使用了未支持的 Windows 盘符。")
    }
    return canonical(parts.reduce(base) { $0.appendingPathComponent($1) })
}

private func readRequest(_ directory: URL, config: Configuration) throws -> Payload {
    let file = directory.appendingPathComponent("request.dat")
    try require(isPhysicalFile(file), "重启请求文件不是普通文件。")
    var text = try String(contentsOf: file, encoding: .utf8)
    text = text.replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
    if text.first == "\u{FEFF}" { text.removeFirst() }
    var lines = text.components(separatedBy: "\n")
    if lines.last == "" { lines.removeLast() }
    try require(lines.count == 4, "重启请求应当正好包含四行。")
    guard let parent = Int(lines[0]), parent > 0 else {
        throw BridgeError.message("重启请求中的父进程编号无效。")
    }
    let executableWindows = try decodeBase64(lines[1])
    let executable = try localPath(for: executableWindows, config: config)
    let argumentsText = try decodeBase64(lines[2])
    let workingWindows = try decodeBase64(lines[3])
    let working = try localPath(for: workingWindows, config: config)
    try require(executable == canonical(config.game), "重启请求指向的不是蓝色星原主程序。")
    try require(working == canonical(config.gameRoot), "重启请求中的工作目录与游戏目录不一致。")
    try require(!argumentsText.contains("\0") && !argumentsText.contains("\r") &&
                !argumentsText.contains("\n"), "重启请求中的参数包含非法字符。")
    return Payload(parentID: parent, executableWindows: executableWindows,
                   executable: executable, arguments: splitWindowsCommandLine(argumentsText),
                   workingDirectoryWindows: workingWindows, workingDirectory: working)
}

private func gameProcesses() -> [Int32] {
    let task = Process()
    let pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-ww", "-axo", "uid=,pid=,comm="]
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    let data: Data
    do {
        try task.run()
        data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return [] }
    } catch {
        return []
    }
    let text = String(decoding: data, as: UTF8.self)
    let currentUID = getuid()
    var result: [Int32] = []
    for line in text.components(separatedBy: .newlines) {
        let pieces = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
        guard pieces.count == 3, UInt32(pieces[0]) == currentUID, let pid = Int32(pieces[1]) else { continue }
        let name = pieces[2].replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/").last?.lowercased() ?? ""
        if name == "azurpromilia.exe" { result.append(pid) }
    }
    return result
}

private final class Bridge {
    let config: Configuration
    var active: ActiveRequest?
    let logHandle: FileHandle
    let programHandle: FileHandle
    let logoutDetector = LogoutTransitionDetector()
    var playerLog: URL?
    var playerLogIdentity: FileIdentity?
    var playerLogOffset: UInt64 = 0
    var playerLogRemainder = ""
    var playerLogLastActivity = ProcessInfo.processInfo.systemUptime
    var logoutCloseRequested = false
    var logoutCloseTask: Process?

    init(config: Configuration) throws {
        self.config = config
        if !fileManager.fileExists(atPath: config.log.path) {
            fileManager.createFile(atPath: config.log.path, contents: nil)
        }
        if !fileManager.fileExists(atPath: config.programLog.path) {
            fileManager.createFile(atPath: config.programLog.path, contents: nil)
        }
        logHandle = try FileHandle(forWritingTo: config.log)
        programHandle = try FileHandle(forWritingTo: config.programLog)
        try logHandle.seekToEnd()
        try programHandle.seekToEnd()
        primePlayerLog()
    }

    deinit {
        try? logHandle.close()
        try? programHandle.close()
    }

    func event(_ name: String, _ fields: [String: Any] = [:]) {
        var record: [String: Any] = ["unix": Date().timeIntervalSince1970, "event": name]
        fields.forEach { record[$0.key] = $0.value }
        guard let data = try? JSONSerialization.data(withJSONObject: record),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let bytes = line.data(using: .utf8) {
            try? logHandle.write(contentsOf: bytes)
            try? logHandle.synchronize()
        }
    }

    func fail(_ message: String, directory: URL? = nil, state: String? = nil) {
        let target = directory ?? active?.directory
        if let target { try? touch(target.appendingPathComponent("failed")) }
        event("failed", ["reason": message, "state": state ?? active?.state.rawValue ?? "validating"])
        active = nil
    }

    func finish(_ result: String, _ fields: [String: Any] = [:]) {
        guard let current = active else { return }
        event(result, fields)
        for name in ["request.dat", "ready", "commit", "armed", "failed", "cancel"] {
            try? fileManager.removeItem(at: current.directory.appendingPathComponent(name))
        }
        try? fileManager.removeItem(at: current.directory)
        active = nil
    }

    func requestRoots() -> [URL] {
        let users = config.prefix.appendingPathComponent("drive_c/users", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(at: users, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries.filter(isPhysicalDirectory).map {
            $0.appendingPathComponent("AppData/LocalLow/manjuu/AzurPromilia/RestartRequests", isDirectory: true)
        }.filter(isPhysicalDirectory)
    }

    func scan() {
        var candidates: [URL] = []
        let pattern = try! NSRegularExpression(pattern: "^[0-9a-fA-F]{32}$")
        for root in requestRoots() {
            guard let entries = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else {
                continue
            }
            for directory in entries where isPhysicalDirectory(directory) {
                let nameRange = NSRange(directory.lastPathComponent.startIndex..<directory.lastPathComponent.endIndex,
                                        in: directory.lastPathComponent)
                guard pattern.firstMatch(in: directory.lastPathComponent, range: nameRange) != nil,
                      isPhysicalFile(directory.appendingPathComponent("request.dat")),
                      !fileManager.fileExists(atPath: directory.appendingPathComponent("cancel").path),
                      !fileManager.fileExists(atPath: directory.appendingPathComponent("failed").path) else { continue }
                candidates.append(directory)
            }
        }
        candidates.sort {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left < right
        }
        guard let directory = candidates.first else { return }
        do {
            let payload = try readRequest(directory, config: config)
            try touch(directory.appendingPathComponent("ready"))
            active = ActiveRequest(directory: directory, payload: payload, state: .waitingCommit,
                                   deadline: ProcessInfo.processInfo.systemUptime + 20)
            event("ready", ["request": directory.lastPathComponent,
                            "parent_id": payload.parentID,
                            "argument_count": payload.arguments.count])
        } catch {
            fail(error.localizedDescription, directory: directory)
        }
    }

    func launch(_ payload: Payload) throws -> Int32 {
        try programHandle.synchronize()
        let task = Process()
        task.executableURL = config.wine
        task.arguments = ["start", "/d", payload.workingDirectoryWindows,
                          payload.executableWindows] + payload.arguments
        task.currentDirectoryURL = payload.workingDirectory
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = programHandle
        task.standardError = programHandle
        task.environment = ProcessInfo.processInfo.environment
        try task.run()
        return task.processIdentifier
    }

    func availablePlayerLogs() -> [URL] {
        let users = config.prefix.appendingPathComponent("drive_c/users", isDirectory: true)
        guard let entries = try? fileManager.contentsOfDirectory(at: users, includingPropertiesForKeys: nil) else {
            return []
        }
        return entries.filter(isPhysicalDirectory).map {
            $0.appendingPathComponent("AppData/LocalLow/manjuu/AzurPromilia/Player.log")
        }.filter(isPhysicalFile).sorted { $0.path < $1.path }
    }

    func playerLogStatus(_ url: URL) -> (FileIdentity, UInt64)? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size >= 0 else { return nil }
        return (FileIdentity(device: info.st_dev, inode: info.st_ino), UInt64(info.st_size))
    }

    func primePlayerLog() {
        guard let log = availablePlayerLogs().first,
              let (identity, size) = playerLogStatus(log) else { return }
        playerLog = log
        playerLogIdentity = identity
        playerLogOffset = size
    }

    func readPlayerLog() {
        if playerLog == nil { playerLog = availablePlayerLogs().first }
        guard let log = playerLog, let (identity, size) = playerLogStatus(log) else { return }
        if identity != playerLogIdentity || size < playerLogOffset {
            playerLogIdentity = identity
            playerLogOffset = 0
            playerLogRemainder = ""
            logoutDetector.reset()
        }
        guard size > playerLogOffset,
              let handle = try? FileHandle(forReadingFrom: log) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: playerLogOffset)
            let data = try handle.readToEnd() ?? Data()
            playerLogOffset += UInt64(data.count)
            guard !data.isEmpty else { return }
            playerLogLastActivity = ProcessInfo.processInfo.systemUptime
            let combined = playerLogRemainder + String(decoding: data, as: UTF8.self)
            if combined.hasSuffix("\n") || combined.hasSuffix("\r") {
                playerLogRemainder = ""
                logoutDetector.feed(combined, now: playerLogLastActivity)
            } else if let newline = combined.lastIndex(of: "\n") {
                let after = combined.index(after: newline)
                logoutDetector.feed(String(combined[...newline]), now: playerLogLastActivity)
                playerLogRemainder = String(combined[after...])
            } else {
                playerLogRemainder = combined
            }
        } catch {
            event("logout_recovery_log_read_failed", ["reason": error.localizedDescription])
        }
    }

    func requestGracefulGameClose() throws -> Process {
        try programHandle.synchronize()
        let task = Process()
        task.executableURL = config.wine
        task.arguments = ["taskkill.exe", "/IM", "AzurPromilia.exe"]
        task.currentDirectoryURL = config.gameRoot
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = programHandle
        task.standardError = programHandle
        task.environment = ProcessInfo.processInfo.environment
        try task.run()
        return task
    }

    func pollLogoutRecovery() {
        readPlayerLog()
        let processes = gameProcesses()
        if logoutCloseRequested {
            if let task = logoutCloseTask, !task.isRunning {
                event("logout_recovery_close_result", ["returncode": task.terminationStatus])
                logoutCloseTask = nil
            }
            if processes.isEmpty {
                event("logout_recovery_completed")
                logoutCloseRequested = false
                logoutDetector.reset()
            }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard active == nil, !processes.isEmpty,
              logoutDetector.shouldRecover(lastActivity: playerLogLastActivity, now: now) else { return }
        logoutDetector.handled = true
        event("logout_transition_failure_detected", [
            "game_pids": processes,
            "quiet_seconds": LogoutTransitionDetector.quietSeconds,
        ])
        do {
            let task = try requestGracefulGameClose()
            logoutCloseTask = task
            logoutCloseRequested = true
            event("logout_recovery_close_requested", ["helper_pid": task.processIdentifier])
        } catch {
            event("logout_recovery_close_failed", ["reason": error.localizedDescription])
        }
    }

    func poll() {
        if active == nil { scan() }
        pollLogoutRecovery()
        guard let current = active else { return }
        if fileManager.fileExists(atPath: current.directory.appendingPathComponent("cancel").path) {
            event("cancelled", ["state": current.state.rawValue])
            active = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        switch current.state {
        case .waitingCommit:
            if fileManager.fileExists(atPath: current.directory.appendingPathComponent("commit").path) {
                do {
                    try touch(current.directory.appendingPathComponent("armed"))
                    current.state = .waitingGameExit
                    current.deadline = now + 65
                    event("armed")
                } catch {
                    fail(error.localizedDescription)
                }
            } else if now >= current.deadline {
                fail("等待游戏确认重启超时。")
            }
        case .waitingGameExit:
            if gameProcesses().isEmpty {
                current.state = .restartDelay
                current.deadline = now + 8
                event("game_exited")
            } else if now >= current.deadline {
                fail("等待游戏退出超时。")
            }
        case .restartDelay:
            guard now >= current.deadline else { return }
            let existing = gameProcesses()
            if let pid = existing.first {
                finish("restart_skipped_existing_game", ["pid": pid])
                return
            }
            do {
                let pid = try launch(current.payload)
                finish("restarted", ["pid": pid])
            } catch {
                fail("重新启动游戏失败：\(error.localizedDescription)")
            }
        }
    }

    func run() {
        event("bridge_started")
        while true {
            autoreleasepool { poll() }
            if fileManager.fileExists(atPath: config.stop.path), active == nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        event("bridge_stopped")
    }
}

private func configuration() throws -> Configuration {
    let arguments = CommandLine.arguments
    guard let rootIndex = arguments.firstIndex(of: "--root"), rootIndex + 1 < arguments.count,
          let sessionIndex = arguments.firstIndex(of: "--session"), sessionIndex + 1 < arguments.count else {
        throw BridgeError.message("用法：AzurRestartBridge --root 安装目录 --session 会话目录")
    }
    let root = URL(fileURLWithPath: arguments[rootIndex + 1], isDirectory: true).standardizedFileURL
    let session = URL(fileURLWithPath: arguments[sessionIndex + 1], isDirectory: true).standardizedFileURL
    try require(isPhysicalDirectory(root), "安装目录不存在或不是普通目录。")
    try require(isPhysicalDirectory(session), "会话目录不存在或不是普通目录。")
    try require(canonical(session.deletingLastPathComponent().deletingLastPathComponent()) == canonical(root),
                "会话目录不属于此安装。")
    let config = Configuration(root: canonical(root), session: canonical(session))
    try require(isPhysicalFile(config.wine), "缺少 Wine 启动程序。")
    return config
}

#if INSTALLER_TESTS
private func runLogoutDetectorSelfTest() -> Bool {
    let failure = """
    Lens.Gameplay.Login.LoginManager:DealLogout()
    [SceneVisibility] UITag page=pagePlatformLogin, active=True
    NullReferenceException: Object reference not set to an instance of an object.
      at Azur.Gameplay.Flows.BaseFlow.Start (Azur.Gameplay.Flows.BaseFlowArgs args)
    [Error] Timer Error! Timer name : TaskActiveNpcRangeCheckRetry
    """
    let detector = LogoutTransitionDetector()
    detector.feed(failure, now: 100)
    guard !detector.shouldRecover(lastActivity: 100, now: 129),
          detector.shouldRecover(lastActivity: 100, now: 131) else { return false }

    let completed = LogoutTransitionDetector()
    completed.feed(failure + "\nAzur.Gameplay.Flows.BaseFlow:Complete()\n", now: 200)
    guard !completed.shouldRecover(lastActivity: 200, now: 240) else { return false }

    let unrelated = LogoutTransitionDetector()
    unrelated.feed("NullReferenceException: Object reference not set\n" +
                   "at Azur.Gameplay.Flows.BaseFlow.Start (args)\n" +
                   "Timer name : TaskActiveNpcRangeCheckRetry\n", now: 300)
    return !unrelated.shouldRecover(lastActivity: 300, now: 340)
}

if CommandLine.arguments.count == 2,
   CommandLine.arguments[1] == "--logout-detector-self-test" {
    if runLogoutDetectorSelfTest() {
        print("logout detector self-test passed")
        exit(0)
    }
    fputs("logout detector self-test failed\n", stderr)
    exit(1)
}
#endif

do {
    let config = try configuration()
    try Bridge(config: config).run()
} catch {
    fputs("更新重启组件未启动：\(error.localizedDescription)\n", stderr)
    exit(1)
}
