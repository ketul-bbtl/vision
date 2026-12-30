import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import VisionApp

private final class BundleMarker {}

private let pattern = InvoicePattern(#"INV-\d{4}-\d{3,6}"#)!

/// A still from the simulated glasses video, as the pixel buffer the scanner receives.
private func frame(_ name: String) throws -> CVPixelBuffer {
    let url = try #require(Bundle(for: BundleMarker.self).url(forResource: name, withExtension: "jpg"))
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, nil, &buffer)
    let pixels = try #require(buffer)
    CVPixelBufferLockBaseAddress(pixels, [])
    defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
    let context = try #require(CGContext(
        data: CVPixelBufferGetBaseAddress(pixels), width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return pixels
}

@Suite struct ReadingTests {
    @Test(arguments: [("valve", "8901234500019"), ("far", "8901234500019"), ("gauge", "8901234500026")])
    func readsBarcode(name: String, expected: String) throws {
        let sighting = try #require(ScanEngine.barcode(in: frame(name)))
        #expect(sighting.code == .barcode(expected))
    }

    @Test func findsWhereTheBarcodeIs() throws {
        let box = try #require(ScanEngine.barcode(in: frame("valve"))).box
        // In this frame the bars sit in the lower half, left of centre.
        #expect(box.midX > 0.4 && box.midX < 0.6)
        #expect(box.midY > 0.5 && box.midY < 0.65)
    }

    @Test func readsInvoiceNumberAtAGlance() throws {
        let sighting = try #require(ScanEngine.invoiceNumber(in: ScanEngine.lines(in: frame("invoice"), level: .fast), matching: pattern))
        #expect(sighting.code == .invoice("INV-2025-1042"))
    }

    /// Quick reading takes this frame, caught mid head turn, for INV-2026-1042.
    @Test func carefulReadingCorrectsAMovingFrame() throws {
        let pixels = try frame("moving")
        let found = try #require(ScanEngine.invoiceNumber(in: ScanEngine.lines(in: pixels, level: .fast), matching: pattern))
        let careful = ScanEngine.invoiceNumber(in: ScanEngine.lines(in: pixels, level: .accurate, around: found.box), matching: pattern)
        #expect(careful?.code == .invoice("INV-2025-1042"))
    }

    @Test func ignoresBlurAndProductText() throws {
        #expect(try ScanEngine.invoiceNumber(in: ScanEngine.lines(in: frame("blur"), level: .fast), matching: pattern) == nil)
        #expect(try ScanEngine.invoiceNumber(in: ScanEngine.lines(in: frame("valve"), level: .fast), matching: pattern) == nil)
        #expect(try ScanEngine.barcode(in: frame("invoice")) == nil)
    }
}

@Suite struct InvoiceNumberTests {
    @Test(arguments: [
        ("INV-2025-1042", "INV-2025-1042"),
        ("Invoice No. INV-2025-1042", "INV-2025-1042"),
        ("No.inv-2025-1042.", "inv-2025-1042"),
        ("INV-2O25-lO42", "INV-2025-1042"),
        ("INV-2025-104O2", "INV-2025-10402"),
    ])
    func findsTheNumberAsPrinted(text: String, number: String) {
        #expect(pattern.find(in: text)?.value == number)
    }

    @Test(arguments: ["Invoice No.", "TAX INVOICE 2025", "INV-20", "PO-3318", "INV/2025/1042", "INV-2025-1042999"])
    func ignoresOtherText(text: String) {
        #expect(pattern.find(in: text) == nil)
    }

    @Test func keepsTheSeparatorsOfAnotherPattern() {
        #expect(InvoicePattern(#"[A-Z]{2}/\d{2}-\d{2}/\d+"#)?.find(in: "Bill: GS/25-26/0042")?.value == "GS/25-26/0042")
    }

    @Test func marksTheRightPlace() throws {
        let text = "No. INV-2O25-lO42 x"
        let found = try #require(pattern.find(in: text))
        #expect(text[found.range] == "INV-2O25-lO42")
    }

    @Test func withoutAPatternNothingIsLookedFor() {
        #expect(InvoicePattern(nil) == nil)
        #expect(InvoicePattern("") == nil)
        #expect(InvoicePattern("INV-(") == nil)
        #expect(!ScanRules().findsSomething)
    }

    @Test func longCodesAreLeftAlone() {
        #expect(!ScanCode.barcode(String(repeating: "x", count: 129)).canBeLookedUp)
        #expect(!ScanCode.barcode("  ").canBeLookedUp)
        #expect(ScanCode.barcode("0012345").canBeLookedUp)
    }
}

@Suite struct ScanVoterTests {
    let code = ScanCode.barcode("8901234500019")
    let start = ContinuousClock.now

    @Test func needsTwoVotes() {
        var voter = ScanVoter()
        #expect(voter.see(code, at: start) == nil)
        #expect(voter.see(code, at: start + .milliseconds(100)) == start)
    }

    @Test func agreementCountsAsTwoVotes() {
        var voter = ScanVoter()
        #expect(voter.see(code, votes: 2, at: start) == start)
    }

    @Test func differentReadsDoNotAddUp() {
        var voter = ScanVoter()
        #expect(voter.see(code, at: start) == nil)
        #expect(voter.see(.barcode("8901234500026"), at: start + .milliseconds(100)) == nil)
    }

    @Test func answersOnceWhileInView() {
        var voter = ScanVoter()
        _ = voter.see(code, at: start)
        _ = voter.see(code, at: start + .milliseconds(100))
        for tenth in 2..<200 {
            #expect(voter.see(code, at: start + .milliseconds(tenth * 100)) == nil)
        }
    }

    @Test func answersAgainAfterLookingAway() {
        var voter = ScanVoter()
        _ = voter.see(code, at: start)
        _ = voter.see(code, at: start + .milliseconds(100))
        #expect(voter.see(code, at: start + .seconds(5)) == nil)
        #expect(voter.see(code, at: start + .milliseconds(5100)) == start + .seconds(5))
    }
}
