import SwiftUI

/// What people read before their voice leaves the phone.
enum LiveVoiceNote {
    static let question = "LiveKit filters out noise and other voices. While the microphone is on, its sound goes live to LiveKit and the speech services it uses, which can include people near you. It is not recorded. You can change this under Voice."
    static let page = "With LiveKit, the sound of the microphone goes live to LiveKit and the speech services it uses, and the answers come in LiveKit's voice. It is not recorded. The iPhone listens and speaks by itself when LiveKit is not available."
}

/// Choose who listens and who speaks the answers, and get the natural voice.
struct VoiceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingRemoval = false
    @State private var isShowingClaude = false
    @State private var isShowingAccount = false
    @State private var isShowingSiri = false

    private var voice: VoiceChoice { model.voice }

    var body: some View {
        NavigationStack {
            Form {
                if model.session.offersLiveVoice {
                    Section {
                        choice("LiveKit", detail: "Best in noisy places", isChosen: model.session.usesLiveVoice == true) { model.useLiveVoice(true) }
                        choice("This iPhone only", detail: "Your voice stays with Apple's recogniser", isChosen: model.session.usesLiveVoice == false) { model.useLiveVoice(false) }
                    } header: {
                        Text("Listening")
                    } footer: {
                        Text(LiveVoiceNote.page)
                    }
                    .listRowBackground(Color.sheet)
                }

                Section {
                    Toggle("Speak answers", isOn: speaksAnswers).foregroundStyle(Color.ink).tint(Color.sky)
                }
                .listRowBackground(Color.sheet)

                Section {
                    choice("Heart", detail: heartDetail, isChosen: voice.isHeartOn, action: voice.useHeart)
                        .disabled(voice.download != .here)
                    download
                    choice("iPhone voice", detail: "Always there, but sounds more like a machine", isChosen: !voice.isHeartOn, action: voice.useThePhonesVoice)
                } header: {
                    Text("Voice")
                } footer: {
                    Text(footer).foregroundStyle(voice.problem == nil ? Color.quiet : Color.bad).contentTransition(.opacity)
                }
                .listRowBackground(Color.sheet)

                Section {
                    Button(model.isSpeaking ? "Stop" : "Hear an example") {
                        if model.isSpeaking { model.stopSpeaking() } else { model.hearVoice() }
                    }
                    .foregroundStyle(Color.ink)
                    .disabled(voice.isHeartOn && voice.status == .loading)
                    if voice.download == .here {
                        Button("Remove the download", role: .destructive) { isConfirmingRemoval = true }
                    }
                } footer: {
                    Text("Heart is a computer voice from the open Kokoro-82M model, run by Google's MediaPipe. Both are under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).")
                        .tint(Color.ink)
                }
                .listRowBackground(Color.sheet)

                Section {
                    if let user = model.session.user {
                        page("Claude", value: model.session.isClaudeReady ? "On" : "Off") { isShowingClaude = true }
                        page("Siri", value: "Hands free") { isShowingSiri = true }
                        page("Account", value: user.name ?? user.username) { isShowingAccount = true }
                    } else {
                        page("Sample data", value: "Sign in") {
                            dismiss()
                            model.session.signOut()
                        }
                    }
                }
                .listRowBackground(Color.sheet)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Voice and account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
            .animation(.settle, value: voice.download == .here)
            .animation(.settle, value: voice.problem)
            .confirmationDialog("Remove Heart from this iPhone?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                Button("Remove", role: .destructive, action: voice.removeDownload)
            } message: {
                Text("This frees \(size). You can download it again.")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.paper)
        .onAppear(perform: voice.warmUp)
        .sheet(isPresented: $isShowingClaude) { ClaudeKeyView() }
        .sheet(isPresented: $isShowingAccount) { AccountView() }
        .sheet(isPresented: $isShowingSiri) { SiriView() }
    }

    private var speaksAnswers: Binding<Bool> {
        Binding(get: { !model.isMuted }, set: { model.isMuted = !$0 })
    }

    private func page(_ name: String, value: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            LabeledContent(name) {
                HStack(spacing: 8) {
                    Text(value).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                }
                .foregroundStyle(Color.quiet)
            }
            .foregroundStyle(Color.ink)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var size: String { voice.file.size.formatted(.byteCount(style: .file)) }

    private var heartDetail: String {
        guard voice.isHeartOn else { return "A natural voice, American English" }
        return switch voice.status {
        case .loading: "Getting ready"
        case .tooSlow: "Too slow at the moment. Tap to try again"
        case .failed: "Did not start. Tap to try again"
        case .off, .ready: voice.excuse.map { "The iPhone voice spoke last, because \(reason(for: $0))" } ?? "A natural voice, American English"
        }
    }

    private func reason(for excuse: NaturalVoice.Excuse) -> String {
        switch excuse {
        case .away: "the iPhone was locked or another app was open"
        case .loading: "Heart was still getting ready"
        case .slow: "Heart took too long"
        case .failed: "Heart could not say it"
        case .noMemory: "the iPhone was short of memory"
        }
    }

    private var footer: String {
        if let problem = voice.problem { return problem }
        if !voice.isSupported { return "Heart needs a real iPhone. It does not run in this simulator." }
        if voice.download == .here { return "The iPhone voice still speaks while the phone is locked or another app is open, because iOS does not let Heart run then." }
        return "One download over Wi-Fi. Keep the app open until it is done. Heart speaks on this iPhone and sends your answers nowhere. Google's MediaPipe, which runs it, sends Google figures about its speed and use."
    }

    @ViewBuilder private var download: some View {
        switch voice.download {
        case .here: EmptyView()
        case .none:
            Button("Download Heart (\(size))", action: voice.startDownload)
                .foregroundStyle(Color.ink)
                .fontWeight(.medium)
                .disabled(!voice.isSupported)
        case .running(let step):
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(name(of: step)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.quiet)
                    if case .loading(let part) = step {
                        ProgressView(value: part).tint(Color.ink)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button("Cancel", action: voice.stopDownload)
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.ink)
                    .frame(minHeight: 44)
            }
        }
    }

    private func name(of step: VoiceDownload.Step) -> String {
        switch step {
        case .waitingForWiFi: "Waiting for Wi-Fi"
        case .loading(let part): "\(part.formatted(.percent.precision(.fractionLength(0)))) of \(size)"
        case .checking, .done: "Checking the file"
        }
    }

    private func choice(_ name: String, detail: String, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(Color.ink)
                    Text(detail).font(.footnote).foregroundStyle(Color.quiet)
                }
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.sky)
                    .opacity(isChosen ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
