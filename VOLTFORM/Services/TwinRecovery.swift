import Foundation
import SwiftData
import SwiftUI

// MARK: - TwinRecovery
//
// The single source of truth for muscle state. Home, Workout, Twin, Recovery
// and notifications all ask this for a report, so the same muscle can never
// show two different numbers. It converts SwiftData sessions into the
// engine's value types and caches the result per minute, so several screens
// (or several calls inside one body) reuse one evaluation.

enum TwinRecovery {

    static func report(profile: UserProfile, sessions: [WorkoutSession], at now: Date = .now) -> TwinRecoveryReport {
        let records = sessions.compactMap(record(from:))
        let minute = Int(now.timeIntervalSince1970 / 60)
        let reported = SorenessStore().recent(now: now)
        let key = CacheKey(
            records: records,
            fitness: profile.fitnessLevelRaw,
            sleep: profile.sleepAverageRaw,
            soreness: profile.sorenessRaw,
            hydration: profile.hydrationRaw,
            reportedSoreness: reported,
            minute: minute
        )

        lock.lock()
        if let entry = cached, entry.key == key {
            lock.unlock()
            return entry.report
        }
        lock.unlock()

        var inputs = recoveryProfile(for: profile)
        inputs.sorenessReports = reported
        let report = MuscleRecoveryEngine.evaluate(
            records: records,
            profile: inputs,
            at: Date(timeIntervalSince1970: TimeInterval(minute * 60))
        )

        lock.lock()
        cached = (key, report)
        lock.unlock()
        return report
    }

    static func recoveryProfile(for profile: UserProfile) -> RecoveryProfile {
        // Both check-in sheets write the latest sleep into profile.sleepAverage,
        // so the profile is the one place every screen reads sleep from.
        RecoveryProfile(
            fitnessLevel: profile.fitnessLevel,
            recentSleepHours: nil,
            statedSleep: profile.sleepAverage,
            soreness: profile.soreness,
            hydration: profile.hydration,
            sorenessReports: [:]
        )
    }

    static func record(from session: WorkoutSession) -> TrainingRecord? {
        guard session.isCompleted else { return nil }
        let exercises = session.exercises.map { log -> TrainedExercise in
            let top = log.sets.map(\.weight).max() ?? 0
            return TrainedExercise(
                name: log.name,
                fallbackGroup: log.muscle,
                completedSets: log.completedSets,
                topWeightKg: top > 0 ? top : nil
            )
        }
        return TrainingRecord(
            id: String(describing: session.persistentModelID),
            name: session.name,
            endDate: session.endDate ?? session.startDate,
            durationMinutes: session.durationMinutes,
            intensity: session.intensity,
            isManualLog: isManualLog(session),
            exercises: exercises
        )
    }

    /// Workouts logged from the "Log a Workout" sheet carry "—" rep ranges.
    static func isManualLog(_ session: WorkoutSession) -> Bool {
        !session.exercises.isEmpty && session.exercises.allSatisfy { $0.repRange == "—" }
    }

    // MARK: Progress (XP is derived from history, never stored as a guess)

    static func xpEvents(from sessions: [WorkoutSession]) -> [XPEvent] {
        sessions.filter(\.isCompleted).map { session in
            XPEvent(
                date: session.endDate ?? session.startDate,
                completedSets: session.totalCompletedSets,
                plannedSets: session.exercises.reduce(0) { $0 + $1.plannedSets },
                isManualLog: isManualLog(session),
                volumeKg: session.totalVolumeKg
            )
        }
    }

    /// When this version first ran on the device. Workouts before it keep the
    /// XP the old rules gave them; the 28,450 XP every profile used to be
    /// seeded with is not carried over, because no workout earned it.
    static let xpCutoverKey = "xp.rulesCutoverDate"

    static var xpRulesCutover: Date {
        if let stored = UserDefaults.standard.object(forKey: xpCutoverKey) as? Date { return stored }
        let now = Date()
        UserDefaults.standard.set(now, forKey: xpCutoverKey)
        return now
    }

    /// Recomputes XP and level from recorded workouts.
    static func refreshProgress(profile: UserProfile, sessions: [WorkoutSession]) {
        let xp = ProgressEngine.totalXP(events: xpEvents(from: sessions), legacyCutover: xpRulesCutover)
        let level = ProgressEngine.level(forXP: xp)
        if profile.xp != xp { profile.xp = xp }
        if profile.level != level { profile.level = level }
    }

    // MARK: Cache

    private struct CacheKey: Equatable {
        let records: [TrainingRecord]
        let fitness: String
        let sleep: String
        let soreness: String
        let hydration: String
        let reportedSoreness: [MuscleRegion: SorenessLevel]
        let minute: Int
    }

    private static let lock = NSLock()
    private static var cached: (key: CacheKey, report: TwinRecoveryReport)?
}

// MARK: - Presentation helpers

extension MuscleStatus {
    var color: Color { Color(hex: hex) }

    var label: String {
        switch self {
        case .recovered: return String(localized: "Recovered")
        case .mostlyRecovered: return String(localized: "Mostly recovered")
        case .recovering: return String(localized: "Recovering")
        case .highFatigue: return String(localized: "High estimated fatigue")
        case .inactive: return String(localized: "No recent training")
        case .insufficientData: return String(localized: "Not enough data")
        }
    }

    /// Short legend label.
    var shortLabel: String {
        switch self {
        case .recovered: return String(localized: "Ready")
        case .mostlyRecovered: return String(localized: "Mostly")
        case .recovering: return String(localized: "Recovering")
        case .highFatigue: return String(localized: "Fatigued")
        case .inactive: return String(localized: "Inactive")
        case .insufficientData: return String(localized: "No data")
        }
    }
}

extension RecoveryGroup {
    var localizedName: String {
        switch self {
        case .chest: return String(localized: "Chest")
        case .shoulders: return String(localized: "Shoulders")
        case .arms: return String(localized: "Arms")
        case .core: return String(localized: "Core")
        case .back: return String(localized: "Back")
        case .glutes: return String(localized: "Glutes")
        case .thighs: return String(localized: "Thighs")
        case .calves: return String(localized: "Calves")
        }
    }
}

extension MuscleRegion {
    var localizedName: String {
        switch self {
        case .chest: return String(localized: "Chest")
        case .deltoidAnterior: return String(localized: "Front Deltoids")
        case .deltoidLateral: return String(localized: "Side Deltoids")
        case .deltoidPosterior: return String(localized: "Rear Deltoids")
        case .biceps: return String(localized: "Biceps")
        case .triceps: return String(localized: "Triceps")
        case .forearms: return String(localized: "Forearms")
        case .abdominals: return String(localized: "Abdominals")
        case .obliques: return String(localized: "Obliques")
        case .trapezius: return String(localized: "Trapezius")
        case .latissimus: return String(localized: "Lats")
        case .lowerBack: return String(localized: "Lower Back")
        case .glutes: return String(localized: "Glutes")
        case .quadriceps: return String(localized: "Quadriceps")
        case .hamstrings: return String(localized: "Hamstrings")
        case .adductors: return String(localized: "Adductors")
        case .calves: return String(localized: "Calves")
        case .tibialis: return String(localized: "Tibialis Anterior")
        }
    }
}

extension MuscleID {
    var localizedName: String {
        switch side {
        case .left: return String(localized: "\(region.localizedName) (left)")
        case .right: return String(localized: "\(region.localizedName) (right)")
        case .center: return region.localizedName
        }
    }
}
