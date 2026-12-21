import AppKit
import UserNotifications

/// Three countdown timers (0–60 min) for the Quick Timer section. Each finishing timer posts a
/// notification, scheduled when it starts so it fires on time even if the app is napping.
/// Ticks once a second, and only while a timer is running.
final class QuickTimers: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = QuickTimers()
    static let count = 3
    static let maxMinutes = 60
    /// Running and finished timers always show in the menu bar, at this text size (the "L" size).
    static let menuBarSize = 13.0

    enum State: Equatable {
        case idle
        case running(end: Date)
        case done
    }

    struct Slot: Identifiable, Equatable {
        let id: Int
        var minutes: Int
        var state: State = .idle

        var isRunning: Bool { if case .running = state { return true } else { return false } }

        /// Seconds left: the full setting when idle, 0 when done.
        func remaining(at now: Date = Date()) -> TimeInterval {
            switch state {
            case .idle:                 return TimeInterval(minutes * 60)
            case .running(let end):     return max(0, end.timeIntervalSince(now))
            case .done:                 return 0
            }
        }
    }

    @Published private(set) var slots: [Slot]

    var anyRunning: Bool { slots.contains(where: \.isRunning) }

    private static let minutesKey = "quickTimerMinutes"
    private var ticker: Timer?

    override init() {
        let saved = UserDefaults.standard.array(forKey: Self.minutesKey) as? [Int] ?? []
        let defaults = [5, 25, 45]
        slots = (0..<Self.count).map { i in
            Slot(id: i, minutes: min(Self.maxMinutes, max(0, i < saved.count ? saved[i] : defaults[i])))
        }
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    // MARK: Actions

    /// Sets a timer's length. Ignored while it's running; clears a finished timer.
    func setMinutes(_ minutes: Int, for id: Int) {
        guard slots.indices.contains(id), !slots[id].isRunning else { return }
        let clamped = min(Self.maxMinutes, max(0, minutes))
        guard clamped != slots[id].minutes || slots[id].state != .idle else { return }
        slots[id].minutes = clamped
        slots[id].state = .idle
        cancelNotification(id)
        UserDefaults.standard.set(slots.map(\.minutes), forKey: Self.minutesKey)
    }

    /// The button: start, or stop (back to the set time). Stopping a finished timer clears "Done".
    func toggle(_ id: Int) {
        guard slots.indices.contains(id) else { return }
        switch slots[id].state {
        case .idle:
            guard slots[id].minutes > 0 else { return }
            let seconds = TimeInterval(slots[id].minutes * 60)
            slots[id].state = .running(end: Date().addingTimeInterval(seconds))
            scheduleNotification(id, after: seconds)
        case .running:
            slots[id].state = .idle
            cancelNotification(id)
        case .done:
            slots[id].state = .idle
        }
        updateTicker()
    }

    // MARK: Ticking

    private func updateTicker() {
        if anyRunning, ticker == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        } else if !anyRunning {
            ticker?.invalidate()
            ticker = nil
        }
    }

    private func tick() {
        let now = Date()
        var finished = false
        for i in slots.indices {
            if case .running(let end) = slots[i].state, end <= now {
                slots[i].state = .done
                finished = true
            }
        }
        if finished { playSoundIfNotificationsOff() }
        objectWillChange.send()   // redraw the countdowns
        updateTicker()
    }

    // MARK: Notifications

    private var notificationsAllowed: Bool?

    private func scheduleNotification(_ id: Int, after seconds: TimeInterval) {
        let center = UNUserNotificationCenter.current()
        let minutes = slots[id].minutes
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
            DispatchQueue.main.async { self?.notificationsAllowed = granted }
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Timer done"
            content.body = minutes == 1 ? "Your 1-minute timer has finished." : "Your \(minutes)-minute timer has finished."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)
            center.add(UNNotificationRequest(identifier: Self.notificationID(id), content: content, trigger: trigger))
        }
    }

    private func cancelNotification(_ id: Int) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID(id)])
    }

    /// Without notification permission there'd be no alert at all, so at least make a sound.
    private func playSoundIfNotificationsOff() {
        if notificationsAllowed != true { NSSound(named: "Glass")?.play() }
    }

    private static func notificationID(_ id: Int) -> String { "quickTimer-\(id)" }

    /// Show the banner and play the sound even while the panel (our app) is in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

enum TimerFormat {
    /// "4:59", "25:00".
    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
