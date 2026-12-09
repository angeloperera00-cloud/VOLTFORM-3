import SwiftUI
import SwiftData

struct ScanResultView: View {
    @Query(sort: \BodyScanResult.date, order: .reverse) private var scans: [BodyScanResult]

    let scan: BodyScanResult
    let onDone: () -> Void

    var body: some View {
        ZStack {
            Color.voltBlack.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    Text("Scan Complete")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.top, 16)
                    Text(scan.date.formatted(.dateTime.weekday(.wide).day().month().hour().minute()))
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.5))

                    DarkWorkoutCard {
                        HStack(spacing: 16) {
                            BodyFigurePlaceholder(dark: true)
                                .frame(width: 80, height: 116)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Estimated body type")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.5))
                                Text(LocalizedStringKey(scan.bodyType.rawValue))
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(Color.voltLime)
                            }
                            Spacer()
                        }
                    }

                    // Only values with a real source: the Vision posture
                    // measurement of this photo (if one was made) and
                    // BMI-based estimates from the user's own height/weight.
                    HStack(spacing: 12) {
                        MetricCard(icon: "figure.stand", title: "Alignment est.",
                                   value: PostureStore.latest.map { "\($0.score)/100" } ?? "—", dark: true)
                        MetricCard(icon: "percent", title: "Est. Body Fat", value: String(format: "%.0f%%", scan.bodyFatPercent), dark: true)
                    }
                    HStack(spacing: 12) {
                        MetricCard(icon: "figure.strengthtraining.traditional", title: "Est. Lean Mass", value: String(format: "%.1f kg", scan.muscleMassKg), dark: true)
                        MetricCard(icon: "scalemass", title: "Estimated from", value: "BMI", dark: true)
                    }

                    Text("Body-fat and lean-mass values are population estimates from your height, weight and sex (BMI-based), not measurements from the photo.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)

                    if scans.count > 1 {
                        scanHistory
                    }

                    PrimaryButton(title: "Done", style: .lime) { onDone() }
                        .padding(.top, 4)
                }
                .padding(20)
            }
        }
        .navigationBarBackButtonHidden(false)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private var scanHistory: some View {
        DarkWorkoutCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Scan History")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                ForEach(scans.prefix(5)) { item in
                    HStack {
                        Text(item.date.formatted(.dateTime.day().month().year()))
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        Text(LocalizedStringKey(item.bodyType.rawValue))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.voltLime)
                        Text(String(format: "%.0f%% BF", item.bodyFatPercent))
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
        }
    }
}

#Preview {
    ScanResultView(scan: PreviewSupport.sampleScan, onDone: {})
        .modelContainer(PreviewSupport.container)
}
