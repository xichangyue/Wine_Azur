import AppKit
import Foundation

func stop(_ message: String) -> Never {
    let alert = NSAlert()
    alert.messageText = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "蓝色星原"
    alert.informativeText = message
    alert.addButton(withTitle: "好")
    NSApplication.shared.activate(ignoringOtherApps: true)
    alert.runModal()
    exit(1)
}

let info = Bundle.main.infoDictionary ?? [:]
guard let root = info["LabRoot"] as? String,
      let script = info["LabScript"] as? String,
      let arguments = info["LabArguments"] as? [String] else {
    stop("快捷方式配置缺失。")
}

let path = root + "/" + script
guard FileManager.default.fileExists(atPath: path) else {
    stop("找不到蓝色星原工作区：\(root)\n项目移动后需要重新创建快捷方式。")
}

if CommandLine.arguments.contains("--check") {
    print("\(path) \(arguments.joined(separator: " "))")
    exit(0)
}

let lock = root + "/state/.wine-session.lock"
if FileManager.default.fileExists(atPath: lock) {
    stop("蓝色星原启动器或游戏已在运行，请使用当前窗口。")
}

let logDirectory = root + "/logs/shortcut"
let log = logDirectory + "/desktop.log"

do {
    try FileManager.default.createDirectory(atPath: logDirectory, withIntermediateDirectories: true)
    try Data().write(to: URL(fileURLWithPath: log))
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: log))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [path] + arguments
    process.currentDirectoryURL = URL(fileURLWithPath: root)
    process.standardOutput = handle
    process.standardError = handle
    process.environment = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": NSHomeDirectory(),
        "TMPDIR": NSTemporaryDirectory(),
        "LANG": "zh_CN.UTF-8"
    ]
    try process.run()
    process.waitUntilExit()
    try handle.close()
    if process.terminationStatus != 0 {
        stop("启动异常结束（\(process.terminationStatus)）。日志：\n\(log)")
    }
} catch {
    stop("启动失败：\(error.localizedDescription)\n日志：\(log)")
}
