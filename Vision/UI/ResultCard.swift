import SwiftUI

/// The result in short, next to the orb or the camera. A tap opens everything the ERP has about it.
struct ResultCard: View {
    let scan: Scan
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(scan.title)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Color.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if scan.hasDetails { Image(systemName: "chevron.up").font(.body.weight(.semibold)).foregroundStyle(Color.quiet) }
                    }
                    MarkedCode(text: scan.code.text)
                }
                summary
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sheet, in: .rect(cornerRadius: 34))
            .contentShape(.rect(cornerRadius: 34))
        }
        .buttonStyle(Pressable())
        .disabled(!scan.hasDetails)
        // It leaves room for the answer. The page with the details grows with the text as far as it is asked to.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHint(scan.hasDetails ? "Shows the details" : "")
        .animation(.settle, value: scan.outcome)
    }

    @ViewBuilder private var summary: some View {
        switch scan.outcome {
        case .lookingUp: EmptyView()
        case .found(.product(let product)):
            ProductFigures(product: product)
            let known = [product.rack.map { ("Rack", $0) }, product.onOrder.map { ("On order", Figures.quantity($0, product.unit)) }].compactMap(\.self)
            if !known.isEmpty {
                HStack(spacing: 24) {
                    ForEach(known, id: \.0) { name, value in
                        HStack(spacing: 5) {
                            Text(name).foregroundStyle(Color.quiet)
                            Text(value).fontWeight(.semibold).foregroundStyle(Color.ink)
                        }
                    }
                }
                .font(.subheadline)
                .lineLimit(1)
            }
        case .found(.invoice(let invoice)): InvoiceFigures(invoice: invoice)
        case .notFound, .failed: Text(scan.help ?? "").font(.subheadline).foregroundStyle(Color.quiet).multilineTextAlignment(.leading).lineLimit(4)
        }
    }
}

/// Everything the ERP has about one result.
struct ResultDetails: View {
    let scan: Scan
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        ScanPhoto(image: scan.photo).frame(width: 68, height: 68)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(scan.title).font(.title3.weight(.bold)).foregroundStyle(Color.ink)
                            MarkedCode(text: scan.code.text)
                        }
                    }
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(Color.ink) }
            .animation(.settle, value: scan.outcome)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.paper)
    }

    @ViewBuilder private var details: some View {
        switch scan.outcome {
        case .lookingUp: EmptyView()
        case .found(.product(let product)): shared { ProductDetails(product: product) }
        case .found(.invoice(let invoice)): shared { InvoiceDetails(invoice: invoice) }
        case .notFound, .failed: Note(text: scan.help ?? "")
        }
    }

    /// The figures, and above them a warning when they are only one of several records.
    private func shared(@ViewBuilder _ details: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if scan.matches > 1 {
                Text("\(SpokenAnswer.count(scan.matches)) records share this code. This is the newest.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.soon)
                    .fixedSize(horizontal: false, vertical: true)
            }
            details()
        }
    }
}

private extension Scan {
    var title: String {
        switch outcome {
        case .lookingUp: "Looking up"
        case .found(.product(let product)): product.name ?? "Product without a name"
        case .found(.invoice(let invoice)): invoice.supplier ?? "Invoice"
        case .notFound: "Not in the ERP"
        case .failed: "No answer from the ERP"
        }
    }

    var hasDetails: Bool {
        if case .found = outcome { true } else { false }
    }

    /// What to do when there is no record.
    var help: String? {
        switch (outcome, code) {
        case (.notFound, .barcode): "The barcode was read, but no product uses it. Add it to the product in the ERP, then scan again."
        case (.notFound, .invoice): "The number was read, but there is no such invoice. Check it against the paper."
        case (.failed(let reason), _): reason
        case (.lookingUp, _), (.found, _): nil
        }
    }
}

private struct ProductFigures: View {
    let product: Product

    var body: some View {
        if product.stock != nil || product.price != nil {
            HStack(alignment: .top, spacing: 36) {
                if let stock = product.stock {
                    Figure(label: "In stock", value: Figures.quantity(stock), unit: product.unit, tone: stock < 10 ? .soon : .ink)
                }
                if let price = product.price {
                    Figure(label: "Price", value: Figures.money(price, product.currency))
                }
            }
        }
    }
}

private struct InvoiceFigures: View {
    let invoice: Invoice

    private var standing: (text: String, tone: Color)? {
        switch invoice.standing(on: .now) {
        case .paid: ("Paid in full", .good)
        case .due(0): ("Due today", .soon)
        case .due(1): ("Due tomorrow", .soon)
        case .due(let days): ("Due in \(days) days", days <= 7 ? .soon : .quiet)
        case .overdue(1): ("1 day overdue", .bad)
        case .overdue(let days): ("\(days) days overdue", .bad)
        case .unpaid, nil: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let balance = invoice.balance, balance > 0 {
                Figure(label: "To pay", value: Figures.money(balance, invoice.currency))
            } else if let total = invoice.total {
                Figure(label: "Total", value: Figures.money(total, invoice.currency))
            }
            if let standing {
                Text(standing.text)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(standing.tone)
            }
        }
    }
}

/// Only what the ERP has. A value it does not keep gets no row, and never a 0.
private struct ProductDetails: View {
    let product: Product

    private var lastBought: String? {
        let cost = product.lastCost.map { Figures.money($0, product.currency) }
        return switch (product.lastBought?.shortDay, cost) {
        case let (day?, cost?): "\(day) at \(cost)"
        case let (day, cost): day ?? cost
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ProductFigures(product: product)
            Rows {
                Row("Rack", product.rack)
                Row("On order", product.onOrder.map { Figures.quantity($0, product.unit) })
                Row("Last bought", lastBought)
                Row("Supplier", product.supplier)
                Row("SKU", product.sku)
                Row("Details", product.detail)
            }
        }
    }
}

private struct InvoiceDetails: View {
    let invoice: Invoice

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            InvoiceFigures(invoice: invoice)
            if !invoice.lines.isEmpty || invoice.tax != nil {
                Rows {
                    ForEach(invoice.lines) { line in
                        let name = line.name ?? "Item without a name"
                        Row(line.quantity.map { "\(Figures.quantity($0)) × \(name)" } ?? name, line.amount.map { Figures.money($0, invoice.currency) } ?? "", isItem: true)
                    }
                    if invoice.hasMoreLines { Row("The ERP has more items", "", isItem: false) }
                    Row(invoice.taxName, invoice.tax.map { Figures.money($0, invoice.currency) })
                }
            }
            Rows {
                Row("Purchase order", invoice.purchaseOrder)
                Row("Issued", invoice.issued?.shortDay)
                Row("Due", invoice.due?.shortDay)
            }
        }
    }
}

// MARK: - Pieces

private struct Figure: View {
    let label: String
    let value: String
    var unit: String?
    var tone: Color = .ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.quiet)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(value)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(tone)
                if let unit {
                    Text(unit).font(.callout).foregroundStyle(Color.quiet)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct Rows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .overlay(alignment: .top) { Rectangle().fill(Color.rule).frame(height: 1) }
    }
}

private struct Row: View {
    let label: String
    /// `nil` leaves the whole row out.
    let value: String?
    let isItem: Bool

    init(_ label: String, _ value: String?, isItem: Bool = false) {
        self.label = label
        self.value = value
        self.isItem = isItem
    }

    var body: some View {
        if let value {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(label).foregroundStyle(isItem ? Color.ink : Color.quiet)
                Spacer(minLength: 0)
                Text(value)
                    .monospacedDigit()
                    .foregroundStyle(Color.ink)
                    .multilineTextAlignment(.trailing)
            }
            .font(.subheadline)
            .padding(.vertical, 11)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.rule).frame(height: 1) }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct Note: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(Color.quiet)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
