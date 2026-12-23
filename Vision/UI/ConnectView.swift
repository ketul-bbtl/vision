import SwiftUI

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var isShowingSetup = false
    @State private var isShowingClaude = false

    private var step: String? {
        if case .connecting(let step) = model.glasses.phase { step } else { nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 24)
            SpecimenLabel()
                .frame(maxWidth: .infinity)
            Spacer(minLength: 24)

            Text("Look at a label.\nHear what the ERP knows.")
                .font(.title.weight(.semibold))
                .foregroundStyle(Color.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(model.glasses.problem ?? "Brainbean Lens reads barcodes and invoice numbers through your Meta glasses or this iPhone's camera.")
                .font(.body)
                .foregroundStyle(model.glasses.problem == nil ? Color.quiet : Color.bad)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .contentTransition(.opacity)

            if model.glasses.problem != nil {
                switch model.glasses.source {
                case .glasses: fix("Check the glasses setup") { isShowingSetup = true }
                case .phone where PhoneCamera.isDenied: fix("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                case .phone: EmptyView()
                }
            }

            actions
                .padding(.top, 28)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .sheet(isPresented: $isShowingSetup) { SetupView() }
        .sheet(isPresented: $isShowingClaude) { ClaudeKeyView() }
        .animation(.settle, value: step)
        .animation(.settle, value: model.glasses.problem)
        #if DEBUG
        // For repeatable checks: xcrun simctl launch booted in.brainbean.vision -sample-video
        // Add "-ask question.wav" to play recorded questions in place of the microphone.
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if model.scans.isEmpty, arguments.contains("-sample-video") { playSample() }
            if let ask = arguments.firstIndex(of: "-ask") {
                model.rehearse(arguments[(ask + 1)...].map { URL(filePath: $0) })
            }
        }
        #endif
    }

    private func fix(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.body.weight(.medium))
            .foregroundStyle(Color.ink)
            .underline()
            .buttonStyle(.plain)
            .padding(.top, 12)
            .transition(.opacity)
    }

    @ViewBuilder private var actions: some View {
        if let step {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(step).foregroundStyle(Color.ink)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                Button(action: model.glasses.disconnect) { Text("Cancel").frame(maxWidth: .infinity) }
                    .sideAction()
            }
            .transition(.opacity)
        } else {
            VStack(spacing: 10) {
                Button(action: connectGlasses) {
                    Text("Connect glasses").foregroundStyle(Color.paper).frame(maxWidth: .infinity)
                }
                .mainAction()
                Button { model.connect(to: .phone) } label: { Text("Use phone camera").frame(maxWidth: .infinity) }
                    .sideAction()
                HStack(spacing: 28) {
                    Button { isShowingClaude = true } label: {
                        Text(model.hasClaudeKey ? "Claude is on" : "Add a Claude key").frame(minHeight: 44).contentShape(.rect)
                    }
                    #if DEBUG
                    Button(action: playSample) {
                        Text("Play the sample video").frame(minHeight: 44).contentShape(.rect)
                    }
                    #endif
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.quiet)
                .buttonStyle(.plain)
            }
            .transition(.opacity)
        }
    }

    private func connectGlasses() {
        #if DEBUG
        // Simulated glasses from an earlier test would be found instead of the real pair.
        SimulatedGlasses.putAway()
        #endif
        model.connect(to: .glasses)
    }

    #if DEBUG
    private func playSample() {
        do {
            try SimulatedGlasses.wear()
            model.connect(to: .glasses)
        } catch {
            assertionFailure("Simulated glasses failed: \(error)")
        }
    }
    #endif
}

/// Shows what the app does: a printed invoice number, marked, and the answer beneath it.
private struct SpecimenLabel: View {
    @State private var isMarked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Invoice No.")
                .font(.footnote)
                .foregroundStyle(Color.quiet)
            Text("INV-2025-1042")
                .font(.system(size: 32, weight: .semibold).width(.condensed))
                .foregroundStyle(isMarked ? Color.onMarker : Color.ink)
                .padding(.horizontal, 5)
                .background(alignment: .leading) {
                    GeometryReader { space in
                        Color.marker.frame(width: isMarked ? space.size.width : 0)
                    }
                }
                .padding(.leading, -5)
                .padding(.top, 2)

            Rectangle().fill(Color.rule).frame(height: 1).padding(.vertical, 16)

            HStack(alignment: .firstTextBaseline) {
                Text("₹48,380 to pay").foregroundStyle(Color.ink)
                Spacer()
                Text("Due in 6 days").foregroundStyle(Color.soon)
            }
            .font(.callout.weight(.medium))
            .opacity(isMarked ? 1 : 0)
            .offset(y: isMarked || reduceMotion ? 0 : 6)
        }
        .padding(22)
        .background(Color.sheet, in: .rect(cornerRadius: 6))
        .compositingGroup()
        .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
        .rotationEffect(.degrees(-2.5))
        .padding(.horizontal, 12)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(reduceMotion ? .linear(duration: 0.2) : .easeInOut(duration: 0.55)) { isMarked = true }
        }
    }
}
