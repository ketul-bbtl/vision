import ActivityKit

/// What the app and its Live Activity both know. Nothing changes in it: it is there while Lens listens.
nonisolated struct ListeningAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {}
}
