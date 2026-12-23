import SwiftUI

struct ResultCard: View {
    let scan: Scan
    let travel: Namespace.ID
    /// 1 when the sheet is open, 0 when only its title shows.
    let openness: CGFloat
    let canScroll: Bool
    @Binding var titleHeight: CGFloat
    @Binding var isScrolledToTop: Bool

    private static let buttonSpace: CGFloat = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                ScanPhoto(image: scan.photo)
                    .matchedGeometryEffect(id: scan.id, in: travel)
                    .frame(width: 68, height: 68)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .contentTransition(.opacity)
                    MarkedCode(text: scan.code.text)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleHeight = $0 }

            ScrollView {
                details
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
            }
            // The last row can always be scrolled clear of the floating buttons.
            .contentMargins(.bottom, Self.buttonSpace, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(!canScroll)
            // Nothing shows through between the buttons once the sheet is down.
            .opacity(min(max(openness * 5, 0), 1))
            .accessibilityHidden(openness < 0.1)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top < 1 } action: { _, isAtTop in isScrolledToTop = isAtTop }
            .onAppear { isScrolledToTop = true }
            // Rows fade out before they reach the buttons, so no line is half hidden by one.
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 36)
                    Color.clear.frame(height: Self.buttonSpace - 4)
                }
            }
        }
        .animation(.settle, value: scan.outcome)
    }

    private var title: String {
        switch scan.outcome {
        case .lookingUp: "Looking up"
        case .found(.product(let product)): product.name
        case .found(.invoice(let invoice)): invoice.supplier
        case .notFound: "Not in the ERP"
        case .failed: "No answer from the ERP"
        }
    }

    @ViewBuilder private var details: some View {
        switch scan.outcome {
        case .lookingUp:
            Color.clear.frame(height: 1)
        case .found(.product(let product)):
            ProductDetails(product: product).transition(.opacity)
        case .found(.invoice(let invoice)):
            InvoiceDetails(invoice: invoice).transition(.opacity)
        case .notFound:
            Note(text: notFoundHelp).transition(.opacity)
        case .failed:
            Note(text: "Check the phone's connection, then look at the label again.").transition(.opacity)
        }
    }

    private var notFoundHelp: String {
        switch scan.code {
        case .barcode: "The barcode was read, but no product uses it. Add it to the product in the ERP, then scan again."
        case .invoice: "The number was read, but there is no such invoice. Check it against the paper."
        }
    }
}

private struct ProductDetails: View {
    let product: Product

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                Figure(label: "In stock", value: "\(product.stock)", unit: product.unit, tone: product.stock < 10 ? .soon : .ink)
                Spacer()
                Figure(label: "Price", value: product.price.rupees)
                Spacer()
            }
            Rows {
                Row("Rack", product.rack)
                Row("On order", "\(product.onOrder) \(product.unit)")
                Row("Last bought", "\(product.lastBought.shortDay) at \(product.lastCost.rupees)")
                Row("Supplier", product.supplier)
                Row("SKU", product.sku)
                Row("Details", product.detail)
            }
        }
    }
}

private struct InvoiceDetails: View {
    let invoice: Invoice

    private var standing: (text: String, tone: Color) {
        switch invoice.standing(on: .now) {
        case .paid: ("Paid in full", .good)
        case .due(0): ("Due today", .soon)
        case .due(1): ("Due tomorrow", .soon)
        case .due(let days): ("Due in \(days) days", days <= 7 ? .soon : .quiet)
        case .overdue(1): ("1 day overdue", .bad)
        case .overdue(let days): ("\(days) days overdue", .bad)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Figure(label: invoice.balance > 0 ? "To pay" : "Total", value: (invoice.balance > 0 ? invoice.balance : invoice.total).rupees)
                Text(standing.text)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(standing.tone)
            }
            Rows {
                ForEach(invoice.lines) { line in
                    Row("\(line.quantity) × \(line.name)", line.amount.rupees, isItem: true)
                }
                Row("GST", invoice.tax.rupees)
            }
            Rows {
                Row("Purchase order", invoice.purchaseOrder)
                Row("Issued", invoice.issued.shortDay)
                Row("Due", invoice.due.shortDay)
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
                    .font(.system(.largeTitle, weight: .semibold).width(.condensed))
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
    let value: String
    let isItem: Bool

    init(_ label: String, _ value: String, isItem: Bool = false) {
        self.label = label
        self.value = value
        self.isItem = isItem
    }

    var body: some View {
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
