import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PomoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        PomoTimerLiveActivity()
    }
}

struct PomoTimerLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PomoTimerAttributes.self) { context in
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.indigo.opacity(0.18))
                        .frame(width: 40, height: 40)
                    Image(systemName: context.attributes.flow ? "infinity" : "timer")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.indigo)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.flow ? "Flow" : "Focus")
                        .font(.system(size: 14, weight: .semibold))
                    let meta = metaLine(for: context.attributes)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                PomoLiveCountdown(attributes: context.attributes)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .padding(16)
            .activityBackgroundTint(Color.black.opacity(0.55))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.attributes.flow ? "infinity" : "timer")
                            .foregroundStyle(.indigo)
                        Text(context.attributes.flow ? "Flow" : "Focus")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PomoLiveCountdown(attributes: context.attributes)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        if let tag = context.attributes.tag, !tag.isEmpty {
                            Text("#\(tag)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let mark = context.attributes.mark, !mark.isEmpty {
                            Text(mark)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.attributes.flow ? "infinity" : "timer")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.indigo)
                    .padding(.leading, 2)
            } compactTrailing: {
                PomoLiveCountdown(attributes: context.attributes)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(width: 54, alignment: .trailing)
            } minimal: {
                Image(systemName: context.attributes.flow ? "infinity" : "timer")
                    .foregroundStyle(.indigo)
            }
            .keylineTint(.indigo)
        }
    }
}

private func metaLine(for attributes: PomoTimerAttributes) -> String {
    var parts: [String] = []
    if let tag = attributes.tag, !tag.isEmpty { parts.append("#\(tag)") }
    if let mark = attributes.mark, !mark.isEmpty { parts.append(mark) }
    return parts.joined(separator: " · ")
}

private struct PomoLiveCountdown: View {
    let attributes: PomoTimerAttributes

    var body: some View {
        if let endDate = attributes.endDate {
            Text(endDate, style: .timer)
        } else {
            Text(attributes.startDate, style: .timer)
        }
    }
}
