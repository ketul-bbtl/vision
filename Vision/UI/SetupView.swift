import SwiftUI

/// What has to be true before the glasses can connect. Most of it happens in Meta's own app.
struct SetupView: View {
    @Environment(\.dismiss) private var dismiss

    private static let steps: [(title: String, detail: String)] = [
        ("Pair the glasses", "In the Meta AI app, pair your glasses and install any update it offers."),
        ("Get your Meta account verified", "Meta asks for a verified developer organisation, with your account added to its team."),
        ("Turn on Developer Mode", "In Meta AI, open Settings, then App Info. Tap the version number five times and switch Developer Mode on."),
        ("Wear them", "Open the glasses, put them on and keep the iPhone close."),
        ("Approve Brainbean Lens", "Tap Connect glasses here. Meta AI opens and asks you to allow Brainbean Lens and the camera."),
        ("Join the glasses' Wi-Fi", "The iPhone asks this the first time video starts. Without it there is no picture."),
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text("\(index + 1)")
                            .font(.title3.weight(.semibold).width(.condensed).monospacedDigit())
                            .foregroundStyle(Color.quiet)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.title).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                            Text(step.detail).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.sheet)
                    .accessibilityElement(children: .combine)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Glasses setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
        }
        .presentationDetents([.large])
        .presentationBackground(Color.paper)
    }
}
