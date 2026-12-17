import ActivityKit
import AVFoundation
import UIKit
import UserNotifications

/// Keeps the app running while an agent works, so a request to the model isn't cut off with a
/// connection error when the user switches apps or locks the phone.
///
/// iOS suspends an app a few seconds after it leaves the screen, which kills its open network
/// connections. A background task buys about 30 seconds; for longer runs the app plays a silent,
/// mixable audio loop (the `audio` background mode), which keeps it alive until the run ends.
@MainActor
final class BackgroundRunner {
    static let shared = BackgroundRunner()

    /// Whether to use the silent audio keep-alive (Settings → Работать в фоне).
    var keepAliveEnabled = true {
        didSet { if !keepAliveEnabled { stopAudio() } else if !active.isEmpty { startAudio() } }
    }

    private var active: Set<String> = []
    private var player: AVAudioPlayer?
    private var taskID: UIBackgroundTaskIdentifier = .invalid
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                // A call or another app took the audio session: resume the loop once it's over.
                if raw == AVAudioSession.InterruptionType.ended.rawValue { self?.resumeAudio() }
            }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshTask() }
        })
    }

    var isWorking: Bool { !active.isEmpty }

    func begin(_ id: String) {
        active.insert(id)
        refreshTask()
        startAudio()
    }

    func end(_ id: String) {
        active.remove(id)
        guard active.isEmpty else { return }
        stopAudio()
        endTask()
    }

    // MARK: Background task

    private func refreshTask() {
        guard !active.isEmpty, taskID == .invalid else { return }
        taskID = UIApplication.shared.beginBackgroundTask(withName: "PocketCode agent") { [weak self] in
            Task { @MainActor in self?.endTask() }
        }
    }

    private func endTask() {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
        taskID = .invalid
    }

    // MARK: Silent audio

    private func startAudio() {
        guard keepAliveEnabled, !active.isEmpty, player == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            // mixWithOthers: the user's music keeps playing, and nothing is ducked.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.volume = 0
            player.prepareToPlay()
            player.play()
            self.player = player
        } catch {
            player = nil
        }
    }

    private func resumeAudio() {
        guard keepAliveEnabled, !active.isEmpty else { return }
        if let player {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
        } else {
            startAudio()
        }
    }

    private func stopAudio() {
        guard let player else { return }
        player.stop()
        self.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// One second of silence as a 16-bit mono WAV file.
    private static let silence: Data = {
        let sampleRate: UInt32 = 8000
        let samples = Int(sampleRate)
        let dataSize = UInt32(samples * 2)
        var d = Data()
        func append<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(sampleRate); append(sampleRate * 2); append(UInt16(2)); append(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); append(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }()
}

// MARK: - Live Activity

/// Starts, updates and ends the agent's Live Activity (Dynamic Island and Lock Screen).
@MainActor
final class LiveActivityCenter {
    static let shared = LiveActivityCenter()
    typealias State = AgentActivityAttributes.ContentState

    var enabled = true {
        didSet { if !enabled { endAll() } }
    }

    private var activities: [String: Activity<AgentActivityAttributes>] = [:]
    private var lastSent: [String: State] = [:]
    private var lastSentAt: [String: Date] = [:]
    private var pending: [String: State] = [:]
    private var flushTasks: [String: Task<Void, Never>] = [:]

    private init() {}

    /// Ends activities left over from a previous launch (after a crash or a forced quit).
    func cleanUpStale() {
        for activity in Activity<AgentActivityAttributes>.activities where !activities.values.contains(where: { $0.id == activity.id }) {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func start(key: String, title: String, context: String, state: State) {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if activities[key] != nil {
            update(key: key, state: state)
            return
        }
        let attributes = AgentActivityAttributes(title: title, context: context)
        do {
            let activity = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil), pushType: nil)
            activities[key] = activity
            lastSent[key] = state
            lastSentAt[key] = Date()
        } catch {
            // Live Activities can be switched off for the app; the agent works the same without them.
        }
    }

    /// Updates are coalesced to about one per second: the system rate-limits them anyway.
    func update(key: String, state: State) {
        guard activities[key] != nil, lastSent[key] != state else { return }
        pending[key] = state
        let elapsed = Date().timeIntervalSince(lastSentAt[key] ?? .distantPast)
        if elapsed >= 1 {
            flush(key)
        } else if flushTasks[key] == nil {
            flushTasks[key] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((1 - elapsed) * 1_000_000_000))
                self?.flushTasks[key] = nil
                self?.flush(key)
            }
        }
    }

    private func flush(_ key: String) {
        guard let activity = activities[key], let state = pending.removeValue(forKey: key) else { return }
        lastSent[key] = state
        lastSentAt[key] = Date()
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    func end(key: String, state: State) {
        flushTasks.removeValue(forKey: key)?.cancel()
        pending[key] = nil
        lastSent[key] = nil
        lastSentAt[key] = nil
        guard let activity = activities.removeValue(forKey: key) else { return }
        Task {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(5 * 60)))
        }
    }

    private func endAll() {
        for key in Array(activities.keys) {
            if let state = lastSent[key] {
                var stopped = state
                stopped.phase = .stopped
                stopped.endedAt = Date()
                end(key: key, state: stopped)
            }
        }
        activities = [:]
    }
}

// MARK: - Notifications

/// Tells the user the agent finished when they aren't looking at the app.
@MainActor
enum AgentNotifier {
    static var enabled = true
    private static var asked = false

    static func requestAuthorizationIfNeeded() {
        guard enabled, !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notifyFinished(title: String, body: String, failed: Bool) {
        guard enabled, UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = failed ? "Ошибка: \(title)" : title
        content.body = body.isEmpty ? (failed ? "Агент остановился с ошибкой." : "Агент закончил работу.") : String(body.prefix(240))
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
