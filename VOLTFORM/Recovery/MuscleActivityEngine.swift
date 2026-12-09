import Foundation

// MARK: - MuscleActivityEngine
//
// Tracks training RECENCY per muscle — a separate question from recovery.
// A muscle can be fully recovered and still not have been trained for weeks.
// The day thresholds are product defaults, not medically established values,
// and describe recorded training only: VOLTFORM never assumes someone is
// physically inactive just because they haven't logged a workout here.

struct ActivityThresholds {
    var reducedActivityDays: Double = 7
    var reminderDays: Double = 14
    /// Blue status starts here.
    var inactiveDays: Double = 30
    var extendedInactivityDays: Double = 60
    var returnToTrainingDays: Double = 90
    /// History window used to learn the user's own rhythm for a muscle.
    var rhythmLookbackDays: Double = 120
}

enum ActivityLevel: Int, Comparable, CaseIterable, Codable {
    case noData = 0
    case active
    case reducedActivity
    case reminder
    case inactive
    case extendedInactivity
    case returnToTraining

    static func < (lhs: ActivityLevel, rhs: ActivityLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum MuscleActivityEngine {

    /// Activity level for one muscle from the dates it was trained.
    /// The two informational levels (reduced / reminder) stretch to the
    /// user's own rhythm: someone who trains calves every 10 days isn't
    /// "reduced" on day 8. The blue thresholds stay fixed so colours mean
    /// the same thing for everyone.
    static func level(stimulusDates: [Date], now: Date, thresholds: ActivityThresholds) -> ActivityLevel {
        guard let last = stimulusDates.filter({ $0 <= now }).max() else { return .noData }
        let days = now.timeIntervalSince(last) / 86400

        var adjusted = thresholds
        if let gap = typicalGapDays(stimulusDates: stimulusDates, now: now, lookbackDays: thresholds.rhythmLookbackDays) {
            adjusted.reducedActivityDays = min(thresholds.inactiveDays - 1, max(thresholds.reducedActivityDays, gap * 1.5))
            adjusted.reminderDays = min(thresholds.inactiveDays - 1, max(thresholds.reminderDays, gap * 2, adjusted.reducedActivityDays + 1))
        }
        return level(forDays: days, thresholds: adjusted)
    }

    static func level(forDays days: Double, thresholds: ActivityThresholds) -> ActivityLevel {
        switch days {
        case thresholds.returnToTrainingDays...: return .returnToTraining
        case thresholds.extendedInactivityDays...: return .extendedInactivity
        case thresholds.inactiveDays...: return .inactive
        case thresholds.reminderDays...: return .reminder
        case thresholds.reducedActivityDays...: return .reducedActivity
        default: return .active
        }
    }

    /// Median gap in days between distinct training days, needing at least
    /// three training days inside the look-back window.
    static func typicalGapDays(stimulusDates: [Date], now: Date, lookbackDays: Double) -> Double? {
        let start = now.addingTimeInterval(-lookbackDays * 86400)
        let days = Set(stimulusDates
            .filter { $0 >= start && $0 <= now }
            .map { Int(floor($0.timeIntervalSince1970 / 86400)) })
            .sorted()
        guard days.count >= 3 else { return nil }
        let gaps = zip(days.dropFirst(), days).map { Double($0 - $1) }.sorted()
        let middle = gaps.count / 2
        return gaps.count % 2 == 0 ? (gaps[middle - 1] + gaps[middle]) / 2 : gaps[middle]
    }
}

// MARK: - TrainingReadinessEngine
//
// Return-to-training guidance. Kept separate from muscle recovery on purpose:
// being "recovered" from the last workout and being conditioned for hard
// training are different things. No percentages of strength or muscle loss
// are ever derived from time off.

enum ReadinessLevel: String, Codable, CaseIterable {
    /// No recorded workouts yet.
    case newUser
    /// Training regularly.
    case regular
    /// 14–29 days since the last recorded workout.
    case gentleReturn
    /// 30–89 days.
    case rebuild
    /// 90+ days.
    case returnToTraining
}

struct TrainingReadiness: Hashable {
    let level: ReadinessLevel
    let daysSinceLastWorkout: Int?

    /// Suggested ceiling on working sets per exercise for the next sessions.
    /// A product recommendation for easing back in — not a measurement.
    var suggestedMaxSetsPerExercise: Int? {
        switch level {
        case .newUser, .returnToTraining: return 2
        case .rebuild: return 2
        case .gentleReturn: return 3
        case .regular: return nil
        }
    }

    /// Whether to steer the user toward lighter, rebuild-style sessions.
    var recommendsGradualReturn: Bool {
        level == .gentleReturn || level == .rebuild || level == .returnToTraining
    }
}

enum TrainingReadinessEngine {
    static func assess(lastWorkout: Date?, now: Date, thresholds: ActivityThresholds) -> TrainingReadiness {
        guard let lastWorkout else { return TrainingReadiness(level: .newUser, daysSinceLastWorkout: nil) }
        let days = max(0, now.timeIntervalSince(lastWorkout) / 86400)
        let level: ReadinessLevel
        switch days {
        case thresholds.returnToTrainingDays...: level = .returnToTraining
        case thresholds.inactiveDays...: level = .rebuild
        case thresholds.reminderDays...: level = .gentleReturn
        default: level = .regular
        }
        return TrainingReadiness(level: level, daysSinceLastWorkout: Int(days))
    }
}
