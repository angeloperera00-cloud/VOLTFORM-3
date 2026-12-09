import Foundation

// MARK: - MuscleBalanceEngine
//
// Training-distribution analysis from RECORDED workouts only. It reports how
// training volume has been spread across muscle groups and paired regions.
// It never claims to measure anatomical size or symmetry — imbalance here
// means "trained more / less", nothing about the body itself.
//
// Volume unit: effective sets = completed sets × involvement weight (the same
// modelling assumptions as recovery, without effort scaling). Bilateral
// regions are counted per side and averaged, so left/right data never
// doubles a region's volume.

enum BalanceComparisonKind: String, CaseIterable, Codable {
    case upperLower, chestBack, frontRearDelts, quadsHamstrings, armsShoulders, coreMajor

    var first: [MuscleRegion] {
        switch self {
        case .upperLower: return [.chest, .deltoidAnterior, .deltoidLateral, .deltoidPosterior, .biceps, .triceps, .forearms, .trapezius, .latissimus]
        case .chestBack: return [.chest]
        case .frontRearDelts: return [.deltoidAnterior]
        case .quadsHamstrings: return [.quadriceps]
        case .armsShoulders: return [.biceps, .triceps]
        case .coreMajor: return [.abdominals, .obliques, .lowerBack]
        }
    }

    var second: [MuscleRegion] {
        switch self {
        case .upperLower: return [.glutes, .quadriceps, .hamstrings, .adductors, .calves, .tibialis]
        case .chestBack: return [.latissimus, .trapezius]
        case .frontRearDelts: return [.deltoidPosterior]
        case .quadsHamstrings: return [.hamstrings]
        case .armsShoulders: return [.deltoidAnterior, .deltoidLateral, .deltoidPosterior]
        case .coreMajor: return [.chest, .latissimus, .trapezius, .glutes, .quadriceps, .hamstrings]
        }
    }

    /// Ratio (first / second) treated as balanced. Product defaults chosen to
    /// flag only clear skews; programmes legitimately differ.
    var balancedRange: ClosedRange<Double> {
        switch self {
        case .upperLower: return 0.5...2.0
        case .chestBack: return 0.67...1.5
        case .frontRearDelts: return 0.5...2.5
        case .quadsHamstrings: return 0.6...2.0
        case .armsShoulders: return 0.5...2.0
        case .coreMajor: return 0.25...1.5
        }
    }

    /// When a side is a sum of several regions, compare per-region averages.
    var averagesRegions: Bool { self != .frontRearDelts && self != .quadsHamstrings }
}

enum BalanceAssessment: String, Codable {
    case balanced, firstHeavier, secondHeavier, notEnoughData
}

struct BalanceComparison: Hashable {
    let kind: BalanceComparisonKind
    let firstSets: Double
    let secondSets: Double
    let assessment: BalanceAssessment

    var ratio: Double? { secondSets > 0 ? firstSets / secondSets : nil }
}

struct SideComparison: Hashable {
    let region: MuscleRegion
    let leftSets: Double
    let rightSets: Double
    var heavierSide: MuscleSide { leftSets >= rightSets ? .left : .right }
}

struct TrainingBalanceReport {
    let windowDays: Int
    let workouts: Int
    /// Effective sets per region (bilateral = per-side average).
    let setsByRegion: [MuscleRegion: Double]
    let setsByGroup: [RecoveryGroup: Double]
    /// Workouts in the window that trained the group (≥ 1 effective set).
    let sessionsByGroup: [RecoveryGroup: Int]
    let comparisons: [BalanceComparison]
    /// Only where unilateral exercises were recorded with a side.
    let sideComparisons: [SideComparison]
    let mostTrained: [RecoveryGroup]
    let leastTrained: [RecoveryGroup]

    /// Needs a few workouts before any distribution is meaningful.
    var hasEnoughData: Bool { workouts >= 3 }
}

struct BalanceSuggestion: Hashable {
    let group: RecoveryGroup
    let exercise: ExerciseDefinition
}

enum MuscleBalanceEngine {
    static let minimumSetsToCompare = 4.0

    /// Effective sets per MuscleID for one exercise (no effort scaling).
    static func effectiveSets(for exercise: TrainedExercise) -> [MuscleID: Double] {
        guard exercise.completedSets > 0 else { return [:] }
        let definition = ExerciseDatabase.definition(named: exercise.name)
        let involvement = definition?.involvement ?? exercise.fallbackGroup?.regionWeights ?? [:]
        var result: [MuscleID: Double] = [:]
        for (region, weight) in involvement {
            let sets = Double(exercise.completedSets) * weight
            if region.isBilateral, definition?.isUnilateral == true, let side = exercise.side, side != .center {
                result[MuscleID(region: region, side: side), default: 0] += sets
            } else {
                for id in region.muscleIDs { result[id, default: 0] += sets }
            }
        }
        return result
    }

    static func analyze(records: [TrainingRecord], now: Date, windowDays: Int = 28) -> TrainingBalanceReport {
        let start = now.addingTimeInterval(-Double(windowDays) * 86400)
        let window = records.filter { $0.endDate > start && $0.endDate <= now && $0.exercises.contains { $0.completedSets > 0 } }

        var perID: [MuscleID: Double] = [:]
        var sessions: [RecoveryGroup: Int] = [:]
        for record in window {
            var recordSets: [MuscleID: Double] = [:]
            for exercise in record.exercises {
                for (id, sets) in effectiveSets(for: exercise) { recordSets[id, default: 0] += sets }
            }
            for (id, sets) in recordSets { perID[id, default: 0] += sets }
            for group in RecoveryGroup.allCases {
                let trained = group.regions.contains { region in
                    region.muscleIDs.map { recordSets[$0] ?? 0 }.max() ?? 0 >= 1
                }
                if trained { sessions[group, default: 0] += 1 }
            }
        }

        var byRegion: [MuscleRegion: Double] = [:]
        for region in MuscleRegion.allCases {
            let values = region.muscleIDs.map { perID[$0] ?? 0 }
            byRegion[region] = values.reduce(0, +) / Double(values.count)
        }
        var byGroup: [RecoveryGroup: Double] = [:]
        for group in RecoveryGroup.allCases {
            byGroup[group] = group.regions.reduce(0) { $0 + (byRegion[$1] ?? 0) }
        }

        let comparisons = BalanceComparisonKind.allCases.map { kind -> BalanceComparison in
            func total(_ regions: [MuscleRegion]) -> Double {
                let sum = regions.reduce(0) { $0 + (byRegion[$1] ?? 0) }
                return kind.averagesRegions ? sum / Double(max(1, regions.count)) : sum
            }
            let a = total(kind.first), b = total(kind.second)
            let assessment: BalanceAssessment
            if window.count < 3 || max(a, b) < minimumSetsToCompare {
                assessment = .notEnoughData
            } else if b == 0 {
                assessment = .firstHeavier
            } else if a == 0 {
                assessment = .secondHeavier
            } else {
                let ratio = a / b
                assessment = kind.balancedRange.contains(ratio) ? .balanced : (ratio > kind.balancedRange.upperBound ? .firstHeavier : .secondHeavier)
            }
            return BalanceComparison(kind: kind, firstSets: a, secondSets: b, assessment: assessment)
        }

        var sides: [SideComparison] = []
        for region in MuscleRegion.allCases where region.isBilateral {
            let l = perID[MuscleID(region: region, side: .left)] ?? 0
            let r = perID[MuscleID(region: region, side: .right)] ?? 0
            if max(l, r) >= minimumSetsToCompare, abs(l - r) / max(l, r) >= 0.25 {
                sides.append(SideComparison(region: region, leftSets: l, rightSets: r))
            }
        }

        let ranked = RecoveryGroup.allCases.sorted { (byGroup[$0] ?? 0) > (byGroup[$1] ?? 0) }
        let most = window.isEmpty ? [] : Array(ranked.filter { (byGroup[$0] ?? 0) > 0 }.prefix(3))
        let least = window.count < 3 ? [] : RecoveryGroup.allCases.filter { (sessions[$0] ?? 0) <= 1 }

        return TrainingBalanceReport(
            windowDays: windowDays, workouts: window.count, setsByRegion: byRegion, setsByGroup: byGroup,
            sessionsByGroup: sessions, comparisons: comparisons, sideComparisons: sides,
            mostTrained: most, leastTrained: least
        )
    }

    /// One exercise per under-trained group, targeting its least-trained region.
    static func suggestions(for report: TrainingBalanceReport) -> [BalanceSuggestion] {
        report.leastTrained.compactMap { group in
            let region = group.regions.min { (report.setsByRegion[$0] ?? 0) < (report.setsByRegion[$1] ?? 0) }
            guard let region, let exercise = ExerciseDatabase.exercises(primarilyTraining: region).first else { return nil }
            return BalanceSuggestion(group: group, exercise: exercise)
        }
    }
}
