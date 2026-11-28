import AppKit
import Darwin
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

func sessionLockIsActive(_ path: String) -> Bool {
    let manager = FileManager.default
    guard manager.fileExists(atPath: path) else { return false }
    guard let data = manager.contents(atPath: path),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let number = object["pid"] as? NSNumber,
          number.int32Value > 1 else { return true }

    errno = 0
    if kill(pid_t(number.int32Value), 0) == 0 || errno == EPERM {
        return true
    }
    guard errno == ESRCH else { return true }
    do {
        try manager.removeItem(atPath: path)
        return false
    } catch {
        return true
    }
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
if sessionLockIsActive(lock) {
    stop("蓝色星原启动器或游戏已在运行，请使用当前窗口。")
}

let logDirectory = root + "/logs/shortcut"
let log = logDirectory + "/desktop.log"

do {
    try FileManager.default.createDirectory(atPath: logDirectory, withIntermediateDirectories: true)
    try Data().write(to: URL(fileURLWithPath: log))
    let environment = [
        "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME=\(NSHomeDirectory())",
        "TMPDIR=\(NSTemporaryDirectory())",
        "LANG=zh_CN.UTF-8"
    ]
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: log))
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
    process.arguments = ["-q", "/dev/null", "/usr/bin/env", "-i"]
        + environment + ["/usr/bin/python3", path] + arguments
    process.currentDirectoryURL = URL(fileURLWithPath: root)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = handle
    process.standardError = handle

    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    application.finishLaunching()

    DispatchQueue.global(qos: .userInitiated).async {
        do {
            try process.run()
            process.waitUntilExit()
            try handle.close()
            let status = process.terminationStatus
            DispatchQueue.main.async {
                if status != 0 {
                    stop("启动异常结束（\(status)）。日志：\n\(log)")
                }
                application.terminate(nil)
            }
        } catch {
            try? handle.close()
            DispatchQueue.main.async {
                stop("启动失败：\(error.localizedDescription)\n日志：\(log)")
            }
        }
    }
    application.run()
    exit(0)
} catch {
    stop("启动失败：\(error.localizedDescription)\n日志：\(log)")
}
