import Foundation

// MARK: - Muscle identity
//
// One language-independent naming system shared by the Digital Twin meshes,
// workout records, the recovery engine and the Recovery previews.
//
//   MuscleRegion   anatomical region, side-agnostic          ("biceps")
//   MuscleID       region + side, the unit the engine tracks  ("biceps_left")
//   RecoveryGroup  the eight Recovery-screen groups            ("arms")
//   MuscleGroup    the six legacy groups stored on old logs    ("Arms")
//
// MuscleID raw values are the material / mesh names the 3D assets must use,
// so a Twin mesh named "quadriceps_left" is recoloured by the engine's
// `quadriceps_left` state with no lookup table in between.

enum MuscleRegion: String, CaseIterable, Codable, Hashable {
    case chest
    case deltoidAnterior = "deltoid_anterior"
    case deltoidLateral = "deltoid_lateral"
    case deltoidPosterior = "deltoid_posterior"
    case biceps
    case triceps
    case forearms
    case abdominals
    case obliques
    case trapezius
    case latissimus
    case lowerBack = "lower_back"
    case glutes
    case quadriceps
    case hamstrings
    case adductors
    case calves
    case tibialis

    /// Midline regions are tracked as one muscle; everything else per side.
    var isBilateral: Bool {
        switch self {
        case .abdominals, .lowerBack: return false
        default: return true
        }
    }

    var muscleIDs: [MuscleID] {
        isBilateral
            ? [MuscleID(region: self, side: .left), MuscleID(region: self, side: .right)]
            : [MuscleID(region: self, side: .center)]
    }

    var recoveryGroup: RecoveryGroup {
        switch self {
        case .chest: return .chest
        case .deltoidAnterior, .deltoidLateral, .deltoidPosterior: return .shoulders
        case .biceps, .triceps, .forearms: return .arms
        case .abdominals, .obliques: return .core
        case .trapezius, .latissimus, .lowerBack: return .back
        case .glutes: return .glutes
        case .quadriceps, .hamstrings, .adductors: return .thighs
        case .calves, .tibialis: return .calves
        }
    }

    /// English display name. Also the String Catalog key for localization.
    var englishName: String {
        switch self {
        case .chest: return "Chest"
        case .deltoidAnterior: return "Front Deltoids"
        case .deltoidLateral: return "Side Deltoids"
        case .deltoidPosterior: return "Rear Deltoids"
        case .biceps: return "Biceps"
        case .triceps: return "Triceps"
        case .forearms: return "Forearms"
        case .abdominals: return "Abdominals"
        case .obliques: return "Obliques"
        case .trapezius: return "Trapezius"
        case .latissimus: return "Lats"
        case .lowerBack: return "Lower Back"
        case .glutes: return "Glutes"
        case .quadriceps: return "Quadriceps"
        case .hamstrings: return "Hamstrings"
        case .adductors: return "Adductors"
        case .calves: return "Calves"
        case .tibialis: return "Tibialis Anterior"
        }
    }
}

enum MuscleSide: String, Codable, Hashable, CaseIterable {
    case left, right, center
}

/// Stable identifier for one independently tracked (and independently
/// coloured) muscle region, e.g. "chest_left", "abdominals", "lower_back".
struct MuscleID: Hashable, Codable, Comparable, CustomStringConvertible {
    let region: MuscleRegion
    let side: MuscleSide

    init(region: MuscleRegion, side: MuscleSide) {
        self.region = region
        self.side = region.isBilateral ? (side == .center ? .left : side) : .center
    }

    var rawValue: String {
        side == .center ? region.rawValue : "\(region.rawValue)_\(side.rawValue)"
    }

    init?(rawValue: String) {
        if let region = MuscleRegion(rawValue: rawValue), !region.isBilateral {
            self.init(region: region, side: .center)
            return
        }
        for side in [MuscleSide.left, .right] {
            let suffix = "_\(side.rawValue)"
            if rawValue.hasSuffix(suffix),
               let region = MuscleRegion(rawValue: String(rawValue.dropLast(suffix.count))),
               region.isBilateral {
                self.init(region: region, side: side)
                return
            }
        }
        return nil
    }

    var description: String { rawValue }

    static func < (lhs: MuscleID, rhs: MuscleID) -> Bool { lhs.rawValue < rhs.rawValue }

    // Persisted as its raw string so stored data stays readable and stable.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let id = MuscleID(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown muscle id \(raw)")
        }
        self = id
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// All 34 tracked muscles in a stable order.
    static let allCases: [MuscleID] = MuscleRegion.allCases.flatMap(\.muscleIDs)
}

// MARK: - The eight Recovery-screen groups

enum RecoveryGroup: String, CaseIterable, Codable, Hashable, Identifiable {
    case chest, shoulders, arms, core, back, glutes, thighs, calves

    var id: String { rawValue }

    var regions: [MuscleRegion] {
        MuscleRegion.allCases.filter { $0.recoveryGroup == self }
    }

    var muscleIDs: [MuscleID] { regions.flatMap(\.muscleIDs) }

    /// English display name. Also the String Catalog key for localization.
    var englishName: String {
        switch self {
        case .chest: return "Chest"
        case .shoulders: return "Shoulders"
        case .arms: return "Arms"
        case .core: return "Core"
        case .back: return "Back"
        case .glutes: return "Glutes"
        case .thighs: return "Thighs"
        case .calves: return "Calves"
        }
    }

    /// Asset-catalog name of the cached anatomical preview render. Until the
    /// renders from VOLTFORM_Muscle_Master exist, the UI falls back to `symbol`.
    var previewAssetName: String { "MusclePreview_\(rawValue)" }

    /// The group's muscles only, tinted at runtime with the status colour.
    var previewOverlayAssetName: String { "MusclePreviewOverlay_\(rawValue)" }

    /// Which side of the Twin best shows this group.
    var preferredFacing: TwinFacing {
        switch self {
        case .back, .glutes, .calves: return .back
        case .shoulders, .arms: return .left
        default: return .front
        }
    }

    var symbol: String {
        switch self {
        case .chest: return "figure.arms.open"
        case .shoulders: return "figure.mixed.cardio"
        case .arms: return "dumbbell"
        case .core: return "figure.core.training"
        case .back: return "figure.climbing"
        case .glutes: return "figure.step.training"
        case .thighs: return "figure.run"
        case .calves: return "figure.walk"
        }
    }
}

// MARK: - Legacy six-group bridge

extension MuscleGroup {
    /// Regions a legacy group covers, with the share of a logged set each one
    /// receives when a log only says e.g. "Legs work" (manual workouts, custom
    /// exercises). These are modelling assumptions, not measured activation.
    var regionWeights: [MuscleRegion: Double] {
        switch self {
        case .chest:
            return [.chest: 1.0]
        case .shoulders:
            return [.deltoidAnterior: 1.0, .deltoidLateral: 0.8, .deltoidPosterior: 0.6]
        case .arms:
            return [.biceps: 1.0, .triceps: 1.0, .forearms: 0.5]
        case .core:
            return [.abdominals: 1.0, .obliques: 0.7]
        case .back:
            return [.latissimus: 1.0, .trapezius: 0.8, .lowerBack: 0.5]
        case .legs:
            return [.quadriceps: 1.0, .hamstrings: 0.8, .glutes: 0.8, .adductors: 0.5, .calves: 0.4]
        }
    }

    var regions: [MuscleRegion] {
        MuscleRegion.allCases.filter { regionWeights[$0] != nil }
    }
}
