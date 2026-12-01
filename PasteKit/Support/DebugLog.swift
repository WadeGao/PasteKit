//
//  DebugLog.swift
//  PasteKit
//
//  只在带 --debug-log 启动时写一行日志，方便排查启动问题。
//

import Foundation

enum DebugLog {

    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("--debug-log")
    }

    private static let url = URL(fileURLWithPath: "/tmp/pastekit-debug.log")

    static func write(_ message: String) {
        guard isEnabled else { return }
        let line = "[\(Date().timeIntervalSince1970)] \(message)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
