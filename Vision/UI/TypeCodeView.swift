import SwiftUI

/// For a label the camera cannot read.
struct TypeCodeView: View {
    private enum Kind: String, CaseIterable {
        case barcode = "Barcode"
        case invoice = "Invoice"
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind = Kind.barcode
    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var kinds: [Kind] {
        Kind.allCases.filter { $0 == .barcode ? model.session.canTypeBarcode : model.session.canTypeInvoice }
    }

    private var code: ScanCode {
        kind == .barcode ? .barcode(text.trimmed) : .invoice(text.trimmed)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if kinds.count > 1 {
                        Picker("Kind", selection: $kind) {
                            ForEach(kinds, id: \.self) { Text($0.rawValue) }
                        }
                        .pickerStyle(.segmented)
                    }
                    TextField(kind == .barcode ? "Barcode or SKU" : "Invoice number", text: $text)
                        .font(.title3.monospacedDigit())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($isTyping)
                        .onSubmit(lookUp)
                    Button("Look up", action: lookUp)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.sky)
                        .disabled(!code.canBeLookedUp)
                } footer: {
                    Text(kind == .barcode ? "Type all the digits under the bars." : "Type it exactly as printed, with the dashes or slashes.")
                }
                .listRowBackground(Color.sheet)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Type a code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() }.tint(Color.ink) }
        }
        .presentationDetents([.medium])
        .presentationBackground(Color.paper)
        .onAppear {
            kind = kinds.first ?? .barcode
            isTyping = true
        }
    }

    private func lookUp() {
        guard code.canBeLookedUp else { return }
        model.lookUp(typed: code)
        dismiss()
    }
}
