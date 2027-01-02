import ActivityKit
import SwiftUI
import WidgetKit

@main
struct VisionStatusBundle: WidgetBundle {
    var body: some Widget { ListeningActivity() }
}

/// On the Lock Screen while Lens listens without a call.
struct ListeningActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ListeningAttributes.self) { _ in
            Label("Brainbean Lens is listening", systemImage: "waveform")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding()
        } dynamicIsland: { _ in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Label("Brainbean Lens is listening", systemImage: "waveform").font(.headline)
                }
            } compactLeading: {
                Image(systemName: "waveform")
            } compactTrailing: {
                Text("Lens")
            } minimal: {
                Image(systemName: "waveform")
            }
        }
    }
}
