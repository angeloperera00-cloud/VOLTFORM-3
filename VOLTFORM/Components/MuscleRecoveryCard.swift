import SwiftUI
import UIKit

struct MuscleRecoveryCard: View {
    let group: RecoveryGroup
    let state: AggregateRecoveryState

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            MusclePreviewThumbnail(group: group, status: state.status)
                .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 6) {
                Text(group.localizedName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.voltTextDark)

                statusLine

                ForEach(detailLines, id: \.text) { line in
                    HStack(spacing: 4) {
                        Image(systemName: line.icon)
                            .font(.system(size: 11))
                        Text(line.text)
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Color.voltTextMuted)
                }
            }

            Spacer(minLength: 8)

            if state.status.hasPercentage, !state.forecast.isEmpty {
                forecastColumn
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.voltCard)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 10, x: 0, y: 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(Text("Opens muscle details"))
    }

    // MARK: Status

    private var statusLine: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state.status.color)
                .frame(width: 8, height: 8)
            if let percentage = state.percentage {
                Text("\(Int(percentage.rounded()))%")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(state.status.color)
                Text("· \(state.status.label)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.voltTextMuted)
            } else {
                Text(state.status.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(state.status.color)
            }
            if state.chronicLowRecovery {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(MuscleStatus.highFatigue.color)
                    .accessibilityLabel(Text("Under 60% for 5 days"))
            }
        }
    }

    private struct DetailLine { let icon: String; let text: String }

    private var detailLines: [DetailLine] {
        switch state.status {
        case .insufficientData:
            return [DetailLine(icon: "plus.circle", text: String(localized: "Record a workout to see this estimate"))]
        case .inactive:
            if let days = state.daysSinceTrained {
                return [
                    DetailLine(icon: "calendar", text: String(localized: "No recorded training for \(Int(days)) days")),
                    DetailLine(icon: "arrow.uturn.up", text: String(localized: "Return gradually, at your own pace"))
                ]
            }
            return [DetailLine(icon: "calendar", text: String(localized: "No training recorded for this group yet"))]
        default:
            var lines: [DetailLine] = []
            if let readyAt = state.readyAt {
                lines.append(DetailLine(icon: "clock", text: String(localized: "Est. ready \(VoltFormat.readyBy(readyAt))")))
            } else {
                lines.append(DetailLine(icon: "checkmark.circle", text: String(localized: "Ready to train")))
            }
            if let last = state.lastTrained {
                lines.append(DetailLine(icon: "calendar", text: String(localized: "Last trained \(VoltFormat.relativeDay(last))")))
            }
            if state.activity >= .reminder, let days = state.daysSinceTrained {
                lines.append(DetailLine(icon: "hourglass", text: String(localized: "\(Int(days)) days since this group was trained")))
            }
            return lines
        }
    }

    // MARK: Forecast

    private var forecastColumn: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text("7-day forecast")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.voltTextMuted)

            SparklineChart(points: state.forecast.map { TrendPoint(date: $0.date, value: $0.percentage) },
                           tint: state.status.color)
                .frame(width: 96, height: 30)

            HStack(spacing: 0) {
                ForEach(state.forecast) { point in
                    Text(point.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(Color.voltTextMuted)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: 96)
        }
    }

    private var accessibilityText: Text {
        var parts = [group.localizedName]
        if let percentage = state.percentage {
            parts.append(String(localized: "\(Int(percentage.rounded())) percent estimated recovery"))
        }
        parts.append(state.status.label)
        parts.append(contentsOf: detailLines.map(\.text))
        return Text(parts.joined(separator: ", "))
    }
}

// MARK: - Preview thumbnail

/// Cached anatomical preview rendered from VOLTFORM_Muscle_Master: a neutral
/// context image plus an overlay containing only the group's muscles, which
/// is tinted with the live status colour (colours are never baked into the
/// images). Two static images per card — no live 3D scene in the list.
/// Falls back to the group's SF Symbol if the renders are missing.
struct MusclePreviewThumbnail: View {
    let group: RecoveryGroup
    let status: MuscleStatus

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.voltDarkCard)
            if UIImage(named: group.previewAssetName) != nil {
                ZStack {
                    Image(group.previewAssetName)
                        .resizable()
                        .scaledToFill()
                    Image(group.previewOverlayAssetName)
                        .resizable()
                        .scaledToFill()
                        .colorMultiply(status.color)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: status)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Image(systemName: group.symbol)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.voltTextDark)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(status.color.opacity(0.85), lineWidth: 2)
        )
        .accessibilityHidden(true)
    }
}
