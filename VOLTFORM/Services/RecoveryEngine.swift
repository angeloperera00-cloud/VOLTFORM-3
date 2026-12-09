import Foundation

// MARK: - Value types

struct TrendPoint: Identifiable {
    let id = UUID()
    let date: Date
    let value: Double
}

/// Six-group view of the shared recovery report, kept for AIProgramEngine
/// and the screens that still think in Chest / Shoulders / Arms / Core /
/// Back / Legs. Always derived from TwinRecovery, so it can never disagree
/// with the Recovery tab or the Twin.
struct MuscleRecovery: Identifiable {
    let muscle: MuscleGroup
    let state: AggregateRecoveryState

    /// nil when there's no meaningful estimate (blue / grey).
    var percentage: Double? { state.percentage }
    var readyBy: Date? { state.readyAt }
    var status: MuscleStatus { state.status }
    /// Below 60 % at each of the last five daily samples.
    var warning: Bool { state.chronicLowRecovery }

    var id: String { muscle.rawValue }
}

// MARK: - RecoveryEngine
//
// Thin compatibility layer. All recovery maths now lives in
// MuscleRecoveryEngine (VOLTFORM/Recovery); see that file for the model.

enum RecoveryEngine {

    static func allRecoveries(profile: UserProfile, sessions: [WorkoutSession], at now: Date = .now, scan: BodyScanResult? = nil) -> [MuscleRecovery] {
        let report = TwinRecovery.report(profile: profile, sessions: sessions, at: now)
        return MuscleGroup.allCases.map { MuscleRecovery(muscle: $0, state: report.legacyGroup($0)) }
    }

    static func sleepThreeDayAverage(checkIns: [DailyRecoveryCheckIn], fallback: Double = 7.4) -> Double {
        let recent = checkIns.sorted { $0.date > $1.date }.prefix(3)
        guard !recent.isEmpty else { return fallback }
        return recent.map(\.sleepHours).reduce(0, +) / Double(recent.count)
    }
}
