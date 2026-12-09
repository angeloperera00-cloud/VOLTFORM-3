import SwiftUI
import SwiftData

struct MainTabView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]
    @Query private var sessions: [WorkoutSession]
    @Query(sort: \BodyScanResult.date, order: .reverse) private var scans: [BodyScanResult]

    @State private var selected: VoltTab = .home
    @ObservedObject private var router = NotificationRouter.shared

    var body: some View {
        Group {
            switch selected {
            case .home: HomeView(switchTab: { selected = $0 })
            case .workout: WorkoutView()
            case .body: BodyView()
            case .recovery: RecoveryView()
            case .profile: ProfileView()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomTabBar(selected: $selected)
        }
        .task { reconcile() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reconcile() }
        }
        .onReceive(router.$destination) { destination in
            guard let destination else { return }
            selected = destination
            router.destination = nil
        }
    }

    /// Runs on launch and every return to the foreground: migrates old
    /// profiles, re-derives XP from history and rebuilds the notification
    /// schedule from the current recovery estimates.
    private func reconcile() {
        guard let profile = profiles.first else { return }
        // Start reading the user's Twin now so the Twin tab opens instantly.
        TwinAssetCache.shared.preload(TwinModel.resolve(stored: profile.twinModelRaw, gender: profile.gender))
        ProfileMigration.runIfNeeded(profile: profile, context: context)
        TwinRecovery.refreshProgress(profile: profile, sessions: sessions)
        NotificationService.reschedule(profile: profile, sessions: sessions, scan: scans.first)
        try? context.save()
    }
}

/// One-time fixes for data created by earlier versions. Workout history is
/// never touched; XP is re-derived from it (see TwinRecovery.refreshProgress).
enum ProfileMigration {
    static let versionKey = "profileMigrationVersion"
    static let currentVersion = 2

    /// What iOS 16+ returns as the device name without the entitlement — the
    /// old onboarding stored it as the user's name.
    static let genericDeviceNames: Set<String> = ["iphone", "ipad", "ipod", "ipod touch"]

    static func runIfNeeded(profile: UserProfile, context: ModelContext) {
        let defaults = UserDefaults.standard
        let version = defaults.integer(forKey: versionKey)
        guard version < currentVersion else { return }

        if version < 1, genericDeviceNames.contains(profile.preferredName.lowercased()) {
            profile.name = ""
        }
        if version < 2 {
            // Earlier scans stored randomly generated per-muscle scores,
            // symmetry, posture and an invented "metabolic age". Clear them;
            // a posture score is kept only if Vision actually measured one.
            let scans = (try? context.fetch(FetchDescriptor<BodyScanResult>())) ?? []
            let hasMeasuredPosture = !PostureStore.entries.isEmpty
            for scan in scans {
                scan.symmetryScore = 0
                scan.metabolicAge = 0
                scan.muscleDistributionRaw = ""
                scan.strongestRaw = ""
                scan.weakestRaw = ""
                scan.suggestedFocusRaw = ""
                if !hasMeasuredPosture { scan.postureScore = 0 }
            }
        }
        defaults.set(currentVersion, forKey: versionKey)
    }
}

#Preview {
    MainTabView()
        .modelContainer(PreviewSupport.container)
}
