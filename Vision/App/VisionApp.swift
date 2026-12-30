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
        #if DEBUG
        let session = PretendTessera.session ?? Session()
        // The sample video needs no sign-in.
        if ProcessInfo.processInfo.arguments.contains("-sample-video"), !ProcessInfo.processInfo.arguments.contains("-pretend-tessera"), session.user == nil {
            session.trySampleData()
        }
        _model = State(initialValue: AppModel(session: session, voice: PretendHeart.choice ?? VoiceChoice()))
        #else
        _model = State(initialValue: AppModel(session: Session()))
        #endif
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
