import MWDATCore
import SwiftUI

@main
struct VisionApp: App {
    @State private var model: AppModel

    init() {
        do {
            try Wearables.configure()
        } catch {
            assertionFailure("Meta SDK did not start: \(error)")
        }
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL(perform: model.glasses.handle)
        }
    }
}
