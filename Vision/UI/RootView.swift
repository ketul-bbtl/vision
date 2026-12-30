import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    private var isWearing: Bool {
        model.glasses.phase == .live || model.glasses.phase == .paused
    }

    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            if model.session.state == .signedOut {
                SignInView()
                    .transition(.opacity)
            } else if isWearing {
                LiveView()
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                ConnectView()
                    .transition(.opacity)
            }
        }
        .animation(.travel, value: isWearing)
        .animation(.travel, value: model.session.state == .signedOut)
    }
}
