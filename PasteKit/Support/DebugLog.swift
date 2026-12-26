//
//  DebugLog.swift
//  PasteKit
//
//  只在带 --debug-log 启动时写一行日志，方便排查启动问题。
//

import Foundation

enum DebugLog {

    /// 启动参数只解析一次；未开启时调用方传进来的消息根本不会构造
    static let isEnabled: Bool = ProcessInfo.processInfo.arguments.contains("--debug-log")

    private static let lock = NSLock()
    private static let fileURL: URL = {
        let directory = AppPaths.logDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("pastekit-debug.log")
    }()

    static func write(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let line = "[\(Date().timeIntervalSince1970)] \(message())\n"
        guard let data = line.data(using: .utf8) else { return }

        lock.lock()
        defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch {
                // 调试日志写不进去也不影响主流程
            }
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
