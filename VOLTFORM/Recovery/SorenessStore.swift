import Foundation

/// User-reported soreness per muscle region. Reports only influence recovery
/// estimates for 72 hours, so they live in a small local store rather than
/// the SwiftData schema. Fully offline; cleared with the rest of local data.
struct SorenessStore {
    struct Report: Codable, Hashable {
        let region: MuscleRegion
        let level: SorenessLevel
        let date: Date
    }

    static let key = "muscleSorenessReports"
    static let window: TimeInterval = 72 * 3600

    var defaults: UserDefaults = .standard

    var reports: [Report] {
        guard let data = defaults.data(forKey: Self.key),
              let decoded = try? JSONDecoder().decode([Report].self, from: data) else { return [] }
        return decoded
    }

    /// Latest report per region within the 72-hour window.
    func recent(now: Date = .now) -> [MuscleRegion: SorenessLevel] {
        var latest: [MuscleRegion: Report] = [:]
        for report in reports where now.timeIntervalSince(report.date) <= Self.window && report.date <= now {
            if let existing = latest[report.region], existing.date >= report.date { continue }
            latest[report.region] = report
        }
        return latest.mapValues(\.level)
    }

    /// Records a level for several regions; `nil` clears them ("not sore").
    func record(_ level: SorenessLevel?, for regions: [MuscleRegion], now: Date = .now) {
        var kept = reports.filter { !regions.contains($0.region) && now.timeIntervalSince($0.date) <= Self.window }
        if let level {
            kept.append(contentsOf: regions.map { Report(region: $0, level: level, date: now) })
        }
        defaults.set(try? JSONEncoder().encode(kept), forKey: Self.key)
    }

    func clearAll() {
        defaults.removeObject(forKey: Self.key)
    }
}
