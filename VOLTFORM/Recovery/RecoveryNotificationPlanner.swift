import Foundation

// MARK: - RecoveryNotificationPlanner
//
// Pure planning step: turns a recovery report into the local notifications
// that should be pending right now. NotificationService replaces every
// pending VOLTFORM recovery notification with this plan whenever workouts
// change or the app becomes active, so stale or duplicate alerts can't
// survive. Everything is scheduled ahead of time, which lets iOS deliver it
// while the app is closed without relying on background execution.

struct NotificationPreferences: Codable, Hashable {
    var recoveryReady = true
    var inactivity = true
    var dataNudge = true
    /// Quiet hours (local time). Alerts that would land inside are moved to the end.
    var quietStartHour = 22
    var quietEndHour = 8
    /// Daily "Today: Push Day" reminder on training days.
    var dailyWorkout = true
    var dailyWorkoutHour = 18
    var dailyWorkoutMinute = 0

    static let standard = NotificationPreferences()

    init() {}

    // Settings saved by earlier versions lack the newer keys; missing keys
    // take their defaults instead of discarding the stored preferences.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NotificationPreferences()
        recoveryReady = try c.decodeIfPresent(Bool.self, forKey: .recoveryReady) ?? d.recoveryReady
        inactivity = try c.decodeIfPresent(Bool.self, forKey: .inactivity) ?? d.inactivity
        dataNudge = try c.decodeIfPresent(Bool.self, forKey: .dataNudge) ?? d.dataNudge
        quietStartHour = try c.decodeIfPresent(Int.self, forKey: .quietStartHour) ?? d.quietStartHour
        quietEndHour = try c.decodeIfPresent(Int.self, forKey: .quietEndHour) ?? d.quietEndHour
        dailyWorkout = try c.decodeIfPresent(Bool.self, forKey: .dailyWorkout) ?? d.dailyWorkout
        dailyWorkoutHour = try c.decodeIfPresent(Int.self, forKey: .dailyWorkoutHour) ?? d.dailyWorkoutHour
        dailyWorkoutMinute = try c.decodeIfPresent(Int.self, forKey: .dailyWorkoutMinute) ?? d.dailyWorkoutMinute
    }
}

enum PlannedNotificationKind: String, Codable {
    /// One or more groups reach the ready threshold.
    case ready
    /// One or more groups enter the blue state (no recorded training for 30 days).
    case inactive
    /// One-off nudge for a user with no recorded training.
    case insufficientData
}

struct PlannedNotification: Hashable, Identifiable {
    let id: String
    let kind: PlannedNotificationKind
    let fireDate: Date
    let groups: [RecoveryGroup]
}

enum RecoveryNotificationPlanner {

    static let identifierPrefix = "voltform.recovery."
    /// Groups whose ready times fall within this span share one notification.
    static let readyClusterHours: Double = 3
    /// Don't schedule inactivity alerts further out than this.
    static let inactivityHorizonDays: Double = 60
    static let eveningHour = 18

    static func plan(
        report: TwinRecoveryReport,
        now: Date,
        preferences: NotificationPreferences,
        dataNudgeAlreadySent: Bool,
        inactiveDays: Double = ActivityThresholds().inactiveDays,
        calendar: Calendar = .current
    ) -> [PlannedNotification] {
        var plans: [PlannedNotification] = []

        if preferences.recoveryReady {
            let upcoming = RecoveryGroup.allCases
                .compactMap { group -> (RecoveryGroup, Date)? in
                    guard let readyAt = report.group(group).readyAt, readyAt > now else { return nil }
                    return (group, readyAt)
                }
                .sorted { $0.1 < $1.1 }

            var cluster: [(RecoveryGroup, Date)] = []
            func flush() {
                guard let last = cluster.last else { return }
                let groups = cluster.map(\.0)
                plans.append(PlannedNotification(
                    id: identifierPrefix + "ready." + groups.map(\.rawValue).joined(separator: "-"),
                    kind: .ready,
                    fireDate: shiftOutOfQuietHours(last.1, preferences: preferences, calendar: calendar),
                    groups: groups
                ))
                cluster = []
            }
            for item in upcoming {
                if let first = cluster.first, item.1.timeIntervalSince(first.1) > readyClusterHours * 3600 { flush() }
                cluster.append(item)
            }
            flush()
        }

        if preferences.inactivity {
            var byDay: [Date: [RecoveryGroup]] = [:]
            for group in RecoveryGroup.allCases {
                let state = report.group(group)
                guard state.status != .inactive, let last = state.lastTrained else { continue }
                let crossing = last.addingTimeInterval(inactiveDays * 86400)
                guard crossing > now, crossing.timeIntervalSince(now) <= inactivityHorizonDays * 86400 else { continue }
                byDay[eveningFireDate(after: crossing, calendar: calendar), default: []].append(group)
            }
            for (date, groups) in byDay {
                plans.append(PlannedNotification(
                    id: identifierPrefix + "inactive." + groups.map(\.rawValue).joined(separator: "-"),
                    kind: .inactive,
                    fireDate: shiftOutOfQuietHours(date, preferences: preferences, calendar: calendar),
                    groups: groups
                ))
            }
        }

        if preferences.dataNudge, !report.hasAnyTrainingData, !dataNudgeAlreadySent {
            let date = eveningFireDate(after: now.addingTimeInterval(2 * 86400), calendar: calendar)
            plans.append(PlannedNotification(
                id: identifierPrefix + "data",
                kind: .insufficientData,
                fireDate: shiftOutOfQuietHours(date, preferences: preferences, calendar: calendar),
                groups: []
            ))
        }

        return plans.sorted { $0.fireDate < $1.fireDate }
    }

    /// 18:00 on the day of `date`, or the next day if that has passed.
    static func eveningFireDate(after date: Date, calendar: Calendar) -> Date {
        let evening = calendar.date(bySettingHour: eveningHour, minute: 0, second: 0, of: date) ?? date
        if evening >= date { return evening }
        return calendar.date(byAdding: .day, value: 1, to: evening) ?? evening
    }

    static func shiftOutOfQuietHours(_ date: Date, preferences: NotificationPreferences, calendar: Calendar) -> Date {
        let start = preferences.quietStartHour, end = preferences.quietEndHour
        guard start != end else { return date }
        let hour = calendar.component(.hour, from: date)
        let inQuiet = start > end ? (hour >= start || hour < end) : (hour >= start && hour < end)
        guard inQuiet else { return date }

        guard let endToday = calendar.date(bySettingHour: end, minute: 0, second: 0, of: date) else { return date }
        if endToday > date { return endToday }
        return calendar.date(byAdding: .day, value: 1, to: endToday) ?? endToday
    }
}
