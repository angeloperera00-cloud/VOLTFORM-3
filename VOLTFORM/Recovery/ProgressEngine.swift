import Foundation

// MARK: - ProgressEngine
//
// XP is derived from recorded workouts with fixed rules, so editing or
// deleting a workout corrects XP automatically and no user ever starts with
// invented progress. Rewards favour showing up consistently and coming back,
// never piling on extra volume: XP per workout is capped and only the first
// two workouts of a day earn anything.

struct XPEvent: Hashable {
    let date: Date
    let completedSets: Int
    let plannedSets: Int
    let isManualLog: Bool
    /// Total kg lifted (reps × weight); only used by the legacy rules.
    var volumeKg: Double = 0
}

/// The rules earlier VOLTFORM versions used to award XP. Workouts recorded
/// before the rules changed keep exactly what they earned then, so
/// legitimately earned progress is preserved — while the 28,450 XP every
/// profile used to be seeded with is not, because no workout earned it.
enum LegacyXPRules {
    static func award(for event: XPEvent) -> Int {
        guard event.completedSets > 0 else { return 0 }
        return event.isManualLog ? 40 : 50 + Int(event.volumeKg / 10)
    }
}

struct XPRules {
    var workoutXP = 100
    /// Extra XP for finishing the planned sets, scaled by completion.
    var completionBonusMax = 50
    var manualLogXP = 60
    /// Bonus for the first workout after a break of `returnGapDays`.
    var returnBonus = 50
    var returnGapDays: Double = 14
    var maxRewardedWorkoutsPerDay = 2
    var xpPerLevel = 2500

    static let standard = XPRules()
}

enum ProgressEngine {

    /// Total XP from recorded workouts. Workouts before `legacyCutover` are
    /// valued with the rules that were in force when they were recorded
    /// (`LegacyXPRules`); later ones with `rules`.
    static func totalXP(events: [XPEvent], legacyCutover: Date? = nil, rules: XPRules = .standard,
                        calendar: Calendar = .current) -> Int {
        var total = 0
        var previousDate: Date?
        var rewardedPerDay: [DateComponents: Int] = [:]

        for event in events.sorted(by: { $0.date < $1.date }) where event.completedSets > 0 {
            if let legacyCutover, event.date < legacyCutover {
                total += LegacyXPRules.award(for: event)
                previousDate = event.date
                continue
            }
            let day = calendar.dateComponents([.year, .month, .day], from: event.date)
            let rewardedToday = rewardedPerDay[day, default: 0]
            total += award(for: event, previousWorkout: previousDate, rewardedToday: rewardedToday, rules: rules)
            rewardedPerDay[day] = rewardedToday + 1
            previousDate = event.date
        }
        return total
    }

    static func award(for event: XPEvent, previousWorkout: Date?, rewardedToday: Int, rules: XPRules = .standard) -> Int {
        guard event.completedSets > 0, rewardedToday < rules.maxRewardedWorkoutsPerDay else { return 0 }

        var xp: Int
        if event.isManualLog {
            xp = rules.manualLogXP
        } else {
            let planned = max(1, event.plannedSets)
            let completion = min(1, Double(event.completedSets) / Double(planned))
            xp = rules.workoutXP + Int((Double(rules.completionBonusMax) * completion).rounded())
        }
        if let previousWorkout, event.date.timeIntervalSince(previousWorkout) >= rules.returnGapDays * 86400 {
            xp += rules.returnBonus
        }
        return xp
    }

    static func level(forXP xp: Int, rules: XPRules = .standard) -> Int {
        1 + max(0, xp) / rules.xpPerLevel
    }

    /// XP earned inside the current level and the XP a level spans.
    static func levelProgress(forXP xp: Int, rules: XPRules = .standard) -> (current: Int, needed: Int) {
        (max(0, xp) % rules.xpPerLevel, rules.xpPerLevel)
    }
}
