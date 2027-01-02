import MWDATCore
import SwiftUI

@main
struct VisionApp: App {
    /// There is one for the whole app. Siri also needs it when it starts the app in the background, where
    /// there is no window.
    static let model: AppModel = {
        #if DEBUG
        let session = PretendTessera.session ?? Session()
        // The sample video needs no sign-in.
        if ProcessInfo.processInfo.arguments.contains("-sample-video"), !ProcessInfo.processInfo.arguments.contains("-pretend-tessera"), session.user == nil {
            session.trySampleData()
        }
        return AppModel(session: session, voice: PretendHeart.choice ?? VoiceChoice())
        #else
        return AppModel(session: Session())
        #endif
    }()

    @State private var model: AppModel

    init() {
        do {
            try Wearables.configure()
        } catch {
            assertionFailure("Meta SDK did not start: \(error)")
        }
        _model = State(initialValue: Self.model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.session)
                .task { await model.session.refresh() }
                .onOpenURL(perform: model.glasses.handle)
        }
    }
}
