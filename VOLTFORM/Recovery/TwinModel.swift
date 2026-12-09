import Foundation

/// Which anatomical Digital Twin the user sees. Both bodies share the same 34
/// MuscleIDs, so switching never touches workout history or recovery data.
enum TwinModel: String, CaseIterable, Codable, Identifiable {
    case male
    case female

    var id: String { rawValue }

    /// Bundled USDZ (VOLTFORM/Twin) exported by 3DAssets/Pipeline/export_twin.py.
    var assetName: String {
        switch self {
        case .male: return "TwinMale"
        case .female: return "TwinFemale"
        }
    }

    /// Default when the user hasn't chosen: follows the profile's gender,
    /// male model otherwise. Stored choice always wins.
    static func resolve(stored: String, gender: Gender) -> TwinModel {
        if let model = TwinModel(rawValue: stored) { return model }
        return gender == .female ? .female : .male
    }
}

/// Camera presets for the Twin. Yaw is the rotation applied to the body
/// about its vertical axis (the model faces +Z, its left side is +X).
enum TwinFacing: String, CaseIterable, Identifiable {
    case front, back, left, right

    var id: String { rawValue }

    var yaw: Float {
        switch self {
        case .front: return 0
        case .back: return .pi
        case .left: return -.pi / 2
        case .right: return .pi / 2
        }
    }
}
