import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Brand

/// Local copy of the brand palette: the widget extension does not compile the
/// app's design system, so the literal sRGB values are repeated here.
private enum WidgetBrand {
    /// Primary brand orange — #F26B28.
    static let orange = Color(red: 0.949, green: 0.420, blue: 0.157)
    /// Warm amber — #FFA23A.
    static let amber = Color(red: 1.000, green: 0.635, blue: 0.227)
    /// Deep navy — #131A2E.
    static let navy = Color(red: 0.075, green: 0.102, blue: 0.180)

    /// Signature orange → amber gradient.
    static let gradient = LinearGradient(
        colors: [orange, amber],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Timeline

struct PendingTasksEntry: TimelineEntry {
    let date: Date
    let names: [String]
}

struct PendingTasksProvider: TimelineProvider {
    func placeholder(in context: Context) -> PendingTasksEntry {
        PendingTasksEntry(date: .now, names: ["Approve supplier invoice"])
    }

    func getSnapshot(in context: Context, completion: @escaping (PendingTasksEntry) -> Void) {
        completion(PendingTasksEntry(date: .now, names: AppGroup.pendingNames()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PendingTasksEntry>) -> Void) {
        let entry = PendingTasksEntry(date: .now, names: AppGroup.pendingNames())
        let refresh = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(refresh)))
    }
}

// MARK: - Widget view

struct PendingTasksWidgetView: View {
    var entry: PendingTasksEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if entry.names.isEmpty {
                zeroState
            } else {
                countBlock
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "checklist")
                .font(.caption.weight(.bold))
            Text("Pending tasks")
                .font(.caption.weight(.semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(WidgetBrand.navy.opacity(0.75))
    }

    private var zeroState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(WidgetBrand.navy)
            Text("No pending tasks")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(WidgetBrand.navy)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text("You're all caught up.")
                .font(.caption2)
                .foregroundStyle(WidgetBrand.navy.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private var countBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(entry.names.count)")
                .font(.system(size: 36, weight: .heavy, design: .rounded))
                .foregroundStyle(WidgetBrand.navy)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if family == .systemMedium {
                taskList
            } else if let first = entry.names.first {
                Text(first)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WidgetBrand.navy.opacity(0.9))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if entry.names.count > 1 {
                    Text("+\(entry.names.count - 1) more")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(WidgetBrand.navy.opacity(0.7))
                }
            }
        }
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(entry.names.prefix(2), id: \.self) { name in
                Text(name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WidgetBrand.navy.opacity(0.9))
                    .lineLimit(1)
            }
            if entry.names.count > 2 {
                Text("+\(entry.names.count - 2) more")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WidgetBrand.navy.opacity(0.7))
            }
        }
    }
}

// MARK: - Widget

struct PendingTasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PendingTasksWidget", provider: PendingTasksProvider()) { entry in
            PendingTasksWidgetView(entry: entry)
                // WidgetKit rounds the widget container; the brand gradient fills it.
                .containerBackground(for: .widget) {
                    WidgetBrand.gradient
                }
        }
        .configurationDisplayName("Pending tasks")
        .description("Shows how many user tasks are waiting in your Camunda cluster.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Live Activity

struct PendingTasksLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PendingTasksAttributes.self) { context in
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(WidgetBrand.orange)
                        .frame(width: 42, height: 42)
                    Image(systemName: "checklist")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(WidgetBrand.navy)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pending approvals")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.72))
                    Text("\(context.state.count) waiting")
                        .font(.headline)
                        .foregroundStyle(.white)
                    if let name = context.state.topTaskName {
                        Text(name)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "bell.badge.fill")
                    .font(.title3)
                    .foregroundStyle(WidgetBrand.orange)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .activityBackgroundTint(WidgetBrand.navy)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "checklist")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(WidgetBrand.orange)
                        Text("\(context.state.count)")
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("pending")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let name = context.state.topTaskName {
                        Text(name)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: "checklist")
                    .foregroundStyle(WidgetBrand.orange)
            } compactTrailing: {
                Text("\(context.state.count)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(WidgetBrand.orange)
            } minimal: {
                Text("\(context.state.count)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(WidgetBrand.orange)
            }
            .keylineTint(WidgetBrand.orange)
        }
    }
}
