//
//  TravelrWidget.swift
//  TravelrWidget
//
//  Created by Kyle Hamilton on 11/6/26.
//

import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Control (Action Button, Control Center, Lock Screen)

/// Assign in Settings → Action Button → Controls → Travelr.
struct AddTripIdeaControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Radiance-Studio.Travelr.addTripIdea") {
            ControlWidgetButton(action: OpenTravelrIntent(screen: .addIdea)) {
                Label("Add Trip Idea", systemImage: "airplane.departure")
            }
        }
        .displayName("Add Trip Idea")
        .description("Jot down a new trip idea in Travelr.")
    }
}

// MARK: - Home Screen / Lock Screen widget

struct QuickAddEntry: TimelineEntry {
    let date: Date
}

/// Nothing changes over time, so one entry that never refreshes.
struct QuickAddProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickAddEntry { QuickAddEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (QuickAddEntry) -> Void) {
        completion(QuickAddEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickAddEntry>) -> Void) {
        completion(Timeline(entries: [QuickAddEntry(date: .now)], policy: .never))
    }
}

struct QuickAddWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "airplane.departure")
                    .font(.title2)
            }
            .accessibilityLabel("Add Trip Idea")
        case .accessoryRectangular:
            Label("Add Trip Idea", systemImage: "airplane.departure")
                .font(.headline)
        default:
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "airplane.departure")
                    .font(.title)
                    .foregroundStyle(.white)
                Spacer()
                Text("Add Trip Idea")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Jot it down — AI fills in the rest.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TravelrWidget: Widget {
    let kind: String = "TravelrWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuickAddProvider()) { _ in
            QuickAddWidgetView()
                .containerBackground(for: .widget) {
                    // The app icon's sunset palette.
                    LinearGradient(colors: [Color(red: 0.23, green: 0.11, blue: 0.44),
                                            Color(red: 0.84, green: 0.43, blue: 0.47),
                                            Color(red: 1.0, green: 0.69, blue: 0.48)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .widgetURL(URL(string: "travelr://add-idea"))
        }
        .configurationDisplayName("Add Trip Idea")
        .description("Tap to jot down a new trip idea.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

#Preview(as: .systemSmall) {
    TravelrWidget()
} timeline: {
    QuickAddEntry(date: .now)
}
