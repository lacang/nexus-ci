import WidgetKit
import SwiftUI
import NexusHermesKitUI

@main
struct NexusHermesWidgets: WidgetBundle {
    var body: some Widget {
        HermesLiveActivityWidget()
    }
}

@available(iOS 16.2, *)
struct HermesLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HermesActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(context.state.phase)
                        .font(.caption2)
                        .lineLimit(1)
                }
                if let toolName = context.state.toolName, !toolName.isEmpty {
                    Text(verbatim: toolName)
                        .font(.caption)
                        .lineLimit(1)
                }
                Text(context.state.updatedAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .activityBackgroundTint(Color.black.opacity(0.72))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "sparkles")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.phase)
                        .font(.caption2)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let toolName = context.state.toolName, !toolName.isEmpty {
                        Text(verbatim: toolName)
                            .font(.caption)
                            .lineLimit(1)
                    } else {
                        Text(context.state.phase)
                            .font(.caption)
                    }
                }
            } compactLeading: {
                Image(systemName: "sparkles")
            } compactTrailing: {
                Text(context.state.phase)
                    .font(.caption2)
                    .lineLimit(1)
            } minimal: {
                Image(systemName: "sparkles")
            }
            .widgetURL(HermesDeepLink.conversation(sessionID: context.attributes.sessionID).url)
            .keylineTint(.orange)
        }
    }
}
