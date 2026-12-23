import SwiftUI

struct RecentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.scans) { scan in
                Button {
                    model.open(scan)
                    dismiss()
                } label: {
                    HStack(spacing: 14) {
                        ScanPhoto(image: scan.photo).frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(of: scan)).font(.body.weight(.medium)).foregroundStyle(Color.ink).lineLimit(1)
                            Text(summary(of: scan)).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(scan.time, format: .dateTime.hour().minute())
                            #if DEBUG
                            if let time = scan.answerTime {
                                Text(time.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 2))))
                                    .accessibilityLabel("Answered in \(time.formatted())")
                            }
                            #endif
                        }
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Color.quiet)
                    }
                }
                .listRowBackground(Color.sheet.opacity(0.72))
            }
            // Left clear, so the sheet itself is glass on iOS 26.
            .scrollContentBackground(.hidden)
            .navigationTitle("Recent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
        }
        .presentationDetents([.medium, .large])
    }

    private func title(of scan: Scan) -> String {
        switch scan.outcome {
        case .found(.product(let product)): product.name
        case .found(.invoice(let invoice)): invoice.supplier
        case .lookingUp, .notFound, .failed: scan.code.text
        }
    }

    private func summary(of scan: Scan) -> String {
        switch scan.outcome {
        case .found(.product(let product)): "\(product.stock) \(product.unit) in rack \(product.rack)"
        case .found(.invoice(let invoice)): "\(invoice.number), \(invoice.balance > 0 ? "\(invoice.balance.rupees) to pay" : "paid")"
        case .lookingUp: "Looking up"
        case .notFound: "Not in the ERP"
        case .failed: "No answer from the ERP"
        }
    }
}
