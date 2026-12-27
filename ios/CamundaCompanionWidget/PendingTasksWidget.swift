import ActivityKit
import SwiftUI
import WidgetKit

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

struct PendingTasksWidgetView: View {
    var entry: PendingTasksEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Pending tasks", systemImage: "checklist")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("\(entry.names.count)")
                .font(.system(size: 36, weight: .bold, design: .rounded))
            if let first = entry.names.first {
                Text(first)
                    .font(.caption)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct PendingTasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PendingTasksWidget", provider: PendingTasksProvider()) { entry in
            PendingTasksWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Pending tasks")
        .description("Shows how many user tasks are waiting in your Camunda cluster.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct PendingTasksLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PendingTasksAttributes.self) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Pending approvals", systemImage: "checklist")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(context.state.count) waiting")
                        .font(.headline)
                    if let name = context.state.topTaskName {
                        Text(name)
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Image(systemName: "bell.badge")
                    .font(.title2)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(context.state.count)", systemImage: "checklist")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("pending")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let name = context.state.topTaskName {
                        Text(name)
                            .font(.caption)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: "checklist")
            } compactTrailing: {
                Text("\(context.state.count)")
            } minimal: {
                Text("\(context.state.count)")
            }
        }
    }
}
