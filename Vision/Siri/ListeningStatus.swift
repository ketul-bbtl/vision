import ActivityKit

/// The Live Activity while Lens listens without a call. iOS stops the microphone without one.
nonisolated enum ListeningStatus {
    static func show() throws {
        _ = try Activity.request(attributes: ListeningAttributes(), content: .init(state: .init(), staleDate: nil))
    }

    /// Takes away those that are there now, and none that is shown later.
    static func hide() {
        let old = Set(Activity<ListeningAttributes>.activities.map(\.id))
        guard !old.isEmpty else { return }
        Task {
            for activity in Activity<ListeningAttributes>.activities where old.contains(activity.id) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
