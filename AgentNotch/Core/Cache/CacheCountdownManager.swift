import AppKit
import Foundation

/// Tracks how much time remains before each tool's prompt cache expires.
///
/// The cache has a sliding TTL: every time a message is written that reads or
/// creates cached tokens, the countdown resets to the full TTL. Sound alerts are
/// played at predefined milestones (subtle from 1:30 down to 0:30, prominent from
/// 0:20 until expiry).
@MainActor
final class CacheCountdownManager: ObservableObject {
    static let shared = CacheCountdownManager()

    enum Source: String, CaseIterable, Identifiable {
        case claudeCode = "Claude Code"
        case codex = "Codex"

        var id: String { rawValue }
    }

    /// Remaining seconds until expiry, refreshed every second.
    @Published private(set) var claudeRemaining: TimeInterval = 0
    @Published private(set) var codexRemaining: TimeInterval = 0

    /// True while the countdown for the source is running.
    @Published private(set) var claudeActive = false
    @Published private(set) var codexActive = false

    /// Subtle alerts: 1:30, 1:00, then every 10s down to 0:40.
    private static let subtleMilestones: Set<Int> = [90, 60, 50, 40]
    /// Prominent alerts: 0:30, 0:20, 0:10 and expiry.
    private static let prominentMilestones: Set<Int> = [30, 20, 10, 0]

    private struct Tracker {
        var lastTouch: Date?
        var announced: Set<Int> = []
    }

    private var claude = Tracker()
    private var codex = Tracker()
    private var ticker: Timer?

    private let subtleSound = NSSound(named: "Tink")
    private let prominentSound = NSSound(named: "Sosumi")

    private init() {}

    /// Resets the sliding TTL for a source. Call whenever a message used cached tokens.
    func markActivity(_ source: Source) {
        switch source {
        case .claudeCode:
            claude.lastTouch = Date()
            claude.announced = []
        case .codex:
            codex.lastTouch = Date()
            codex.announced = []
        }
        ensureTicker()
    }

    private func ensureTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        tick()
    }

    private func tick() {
        let ttl = TimeInterval(AppSettings.shared.cacheTimerTtlSeconds)
        tick(source: .claudeCode, tracker: &claude, remaining: &claudeRemaining, active: &claudeActive, ttl: ttl)
        tick(source: .codex, tracker: &codex, remaining: &codexRemaining, active: &codexActive, ttl: ttl)

        if !claudeActive && !codexActive {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func tick(source: Source, tracker: inout Tracker, remaining: inout TimeInterval, active: inout Bool, ttl: TimeInterval) {
        guard let last = tracker.lastTouch else {
            remaining = 0
            active = false
            return
        }

        let value = max(0, ttl - Date().timeIntervalSince(last))
        remaining = value
        active = value > 0

        guard AppSettings.shared.enableCacheTimer else { return }

        let rounded = Int(value.rounded(.down))
        guard !tracker.announced.contains(rounded) else { return }

        tracker.announced.insert(rounded)

        if Self.prominentMilestones.contains(rounded) {
            playProminent()
        } else if Self.subtleMilestones.contains(rounded) {
            playSubtle()
        }
    }

    private func playSubtle() {
        guard AppSettings.shared.cacheTimerSoundsEnabled else { return }
        subtleSound?.play()
    }

    private func playProminent() {
        guard AppSettings.shared.cacheTimerSoundsEnabled else { return }
        prominentSound?.play()
    }
}