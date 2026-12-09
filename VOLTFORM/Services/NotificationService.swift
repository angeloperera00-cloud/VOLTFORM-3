import Foundation
import UserNotifications

enum NotificationService {

    /// Matches the toggle in Profile → App Preferences.
    static let enabledKey = "notificationsEnabled"
    static let preferencesKey = "notificationPreferences"
    /// Set once the one-off "record a workout" nudge has been scheduled.
    static let dataNudgeKey = "notifications.dataNudgeScheduled"
    /// Identifier prefix used by the previous per-muscle reminders.
    private static let legacyPrefix = "recovery"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var preferences: NotificationPreferences {
        get {
            guard let data = UserDefaults.standard.data(forKey: preferencesKey),
                  let stored = try? JSONDecoder().decode(NotificationPreferences.self, from: data) else { return .standard }
            return stored
        }
        set {
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: preferencesKey)
        }
    }

    static func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            completion?(granted)
        }
    }

    /// Replaces every pending VOLTFORM recovery notification with the plan
    /// for the current recovery report, and the daily workout reminders with
    /// the current training plan. Call after workouts are added, edited or
    /// deleted, after the plan changes, and whenever the app becomes active.
    /// Does nothing (and schedules nothing) unless the user has granted permission.
    static func reschedule(profile: UserProfile, sessions: [WorkoutSession], scan: BodyScanResult? = nil) {
        scheduleDailyWorkouts(profile: profile, sessions: sessions, scan: scan)
        let report = TwinRecovery.report(profile: profile, sessions: sessions)
        let plans: [PlannedNotification] = isEnabled
            ? RecoveryNotificationPlanner.plan(
                report: report,
                now: .now,
                preferences: preferences,
                dataNudgeAlreadySent: UserDefaults.standard.bool(forKey: dataNudgeKey)
            )
            : []

        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let allowed = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
                || settings.authorizationStatus == .ephemeral

            center.getPendingNotificationRequests { pending in
                let stale = pending.map(\.identifier).filter {
                    $0.hasPrefix(RecoveryNotificationPlanner.identifierPrefix) || $0.hasPrefix(legacyPrefix)
                }
                center.removePendingNotificationRequests(withIdentifiers: stale)
                guard allowed else { return }

                for plan in plans {
                    let request = UNNotificationRequest(
                        identifier: plan.id,
                        content: content(for: plan),
                        trigger: UNCalendarNotificationTrigger(
                            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: plan.fireDate),
                            repeats: false
                        )
                    )
                    center.add(request) { error in
                        if error == nil, plan.kind == .insufficientData {
                            UserDefaults.standard.set(true, forKey: dataNudgeKey)
                        }
                    }
                }
            }
        }
    }

    // MARK: Daily workout reminder

    /// One reminder per training day at the chosen time (default 18:00), a
    /// week ahead. Rest and cardio days get none; today's is skipped once a
    /// workout is completed. Controlled by its own toggle in App Preferences.
    static func scheduleDailyWorkouts(profile: UserProfile, sessions: [WorkoutSession], scan: BodyScanResult?) {
        let prefs = preferences
        var reminders: [PlannedWorkoutReminder] = []
        if prefs.dailyWorkout {
            let plan = AIProgramEngine.reminderSchedule(profile: profile, scan: scan, sessions: sessions)
            let trainedToday = sessions.contains { $0.isCompleted && Calendar.current.isDateInToday($0.endDate ?? $0.startDate) }
            reminders = WorkoutReminderPlanner.plan(
                schedule: plan.schedule, today: plan.today, now: .now,
                hour: prefs.dailyWorkoutHour, minute: prefs.dailyWorkoutMinute,
                trainedToday: trainedToday
            )
        }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let allowed = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
                || settings.authorizationStatus == .ephemeral
            center.getPendingNotificationRequests { pending in
                let stale = pending.map(\.identifier).filter { $0.hasPrefix(WorkoutReminderPlanner.identifierPrefix) }
                center.removePendingNotificationRequests(withIdentifiers: stale)
                guard allowed else { return }
                for reminder in reminders {
                    let request = UNNotificationRequest(
                        identifier: reminder.id,
                        content: content(for: reminder),
                        trigger: UNCalendarNotificationTrigger(
                            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate),
                            repeats: false
                        )
                    )
                    center.add(request)
                }
            }
        }
    }

    static func content(for reminder: PlannedWorkoutReminder) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let name = String(localized: String.LocalizationValue(reminder.workout.name))
        content.title = String(localized: "Today: \(name)")
        content.body = String(localized: "\(reminder.workout.exerciseCount) exercises · about \(reminder.workout.minutes) min")
        content.userInfo = ["deeplink": "voltform://workout"]
        content.sound = .default
        content.threadIdentifier = "voltform.workout"
        content.categoryIdentifier = "voltform.workout.daily"
        return content
    }

    static func content(for plan: PlannedNotification) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let names = ListFormatter.localizedString(byJoining: plan.groups.map(\.localizedName))
        switch plan.kind {
        case .ready:
            content.title = String(localized: "Recovery update")
            content.body = String(localized: "\(names): estimated ready to train.")
            content.userInfo = ["deeplink": "voltform://recovery"]
        case .inactive:
            content.title = String(localized: "Ready to rebuild your routine?")
            content.body = String(localized: "You haven't recorded \(names) training in a while. Return at your own pace — or log training you did elsewhere.")
            content.userInfo = ["deeplink": "voltform://twin"]
        case .insufficientData:
            content.title = String(localized: "Update your Digital Twin")
            content.body = String(localized: "Record a workout to unlock your recovery insights.")
            content.userInfo = ["deeplink": "voltform://workout"]
        }
        content.sound = .default
        content.threadIdentifier = "voltform.recovery"
        content.categoryIdentifier = "voltform.recovery.\(plan.kind.rawValue)"
        return content
    }

    static func scheduleWorkoutReminder(at date: Date, workoutName: String) {
        guard date > .now, isEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time to train")
        content.body = String(localized: "\(workoutName) is on your plan today.")
        content.sound = .default

        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(identifier: "workout-\(workoutName)-\(date.timeIntervalSince1970)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }

    static func cancelAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }
}
