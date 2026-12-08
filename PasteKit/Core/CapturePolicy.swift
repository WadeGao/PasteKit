//
//  CapturePolicy.swift
//  PasteKit
//
//  「暂停记录 / 无痕模式」的状态机。
//  暂停到期会自动恢复，界面上的倒计时也依赖这里的 remaining。
//

import Foundation
import AppKit

@MainActor
@Observable
final class CapturePolicy {

    static let shared = CapturePolicy()

    /// 暂停截止时间；nil 表示正常记录中
    private(set) var pausedUntil: Date?

    /// 暂停状态变化时回调（用于刷新菜单栏图标）
    var onPauseChanged: (() -> Void)?

    private var resumeTimer: Timer?

    init() {}

    var isPaused: Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > Date()
    }

    /// 距离自动恢复还剩多少秒
    var remainingSeconds: Int? {
        guard let pausedUntil, pausedUntil > Date() else { return nil }
        return max(0, Int(pausedUntil.timeIntervalSinceNow.rounded(.up)))
    }

    /// 暂停一段时间。重复调用会顺延。
    func pause(minutes: Double) {
        pause(seconds: minutes * 60)
    }

    func pause(seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        pausedUntil = until
        scheduleAutoResume(at: until)
        onPauseChanged?()
    }

    /// 手动恢复
    func resume() {
        resumeTimer?.invalidate()
        resumeTimer = nil
        pausedUntil = nil
        onPauseChanged?()
    }

    /// 供状态栏菜单展示
    var pauseMenuTitle: String {
        guard let remaining = remainingSeconds else { return "暂停记录" }
        return "已暂停（\(Self.format(remaining))）"
    }

    static func format(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let secs = seconds % 60
        return String(format: "%d:%02d", minutes, secs)
    }

    private func scheduleAutoResume(at date: Date) {
        resumeTimer?.invalidate()
        let timer = Timer(timeInterval: max(0.5, date.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pausedUntil = nil
                self?.resumeTimer = nil
                self?.onPauseChanged?()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        resumeTimer = timer
    }
}
