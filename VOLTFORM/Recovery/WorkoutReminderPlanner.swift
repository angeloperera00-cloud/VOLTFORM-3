import Foundation

// MARK: - Daily workout reminder
//
// One local notification per training day at the user's chosen time
// (default 18:00): "Today: Push Day" · "6 exercises · about 55 min".
// Training days only — rest and cardio days get nothing. Planned a week
// ahead and replaced whenever the app becomes active or a workout changes,
// so today's reminder always reflects today's plan, and it is skipped once
// today's workout is done.

struct WorkoutSummary: Hashable {
    let name: String
    let exerciseCount: Int
    let minutes: Int
}

struct PlannedWorkoutReminder: Hashable, Identifiable {
    let id: String
    let fireDate: Date
    let workout: WorkoutSummary
}

enum WorkoutReminderPlanner {

    static let identifierPrefix = "voltform.workout."
    static let horizonDays = 7

    /// - Parameters:
    ///   - schedule: training day workouts by weekday (Monday = 0 … Sunday = 6).
    ///   - today: today's workout if it differs from the weekly schedule
    ///     (VOLTFORM's plan can swap in a better-recovered session).
    ///   - trainedToday: a workout was already completed today.
    static func plan(
        schedule: [Int: WorkoutSummary],
        today: WorkoutSummary? = nil,
        now: Date,
        hour: Int,
        minute: Int,
        trainedToday: Bool,
        calendar: Calendar = .current
    ) -> [PlannedWorkoutReminder] {
        let startOfToday = calendar.startOfDay(for: now)
        var reminders: [PlannedWorkoutReminder] = []
        for offset in 0..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday),
                  let fire = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  fire > now else { continue }
            if offset == 0 && trainedToday { continue }
            let weekday = CustomPlan.weekdayIndex(of: day, calendar: calendar)
            guard var workout = schedule[weekday] else { continue }
            if offset == 0, let today { workout = today }
            guard workout.exerciseCount > 0 else { continue }
            let stamp = calendar.dateComponents([.year, .month, .day], from: day)
            let id = identifierPrefix + String(format: "%04d-%02d-%02d", stamp.year ?? 0, stamp.month ?? 0, stamp.day ?? 0)
            reminders.append(PlannedWorkoutReminder(id: id, fireDate: fire, workout: workout))
        }
        return reminders
    }
}
