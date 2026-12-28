import AppKit
import XCTest
@testable import MarkdownCore
@testable import MarkdownEditor

/// Images on the last line and under a wrapped source.
@MainActor
final class BarePathImageTests: XCTestCase {
    var dir: URL!
    /// Named as macOS names a screenshot: spaces, and U+202F before "AM".
    var shot: URL!

    override func setUp() async throws {
        dir = try fixtureDirectory("bare-path")
        shot = dir.appendingPathComponent("Screenshot 2026-12-29 at 8.15.30\u{202F}AM.png")
        try writeRedPNG(shot)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: What is drawn

    func testMarkdownImageOnLastLineDrawsItsPixels() async throws {
        let e = try await loadedEditor(String(repeating: "filler line\n", count: 60) + "![x](<\(shot.path)>)")
        XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400)
    }

    func testWrappedSourceIsNotOverprinted() async throws {
        let deep = dir.appendingPathComponent(String(repeating: "long folder name/", count: 8), isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let file = deep.appendingPathComponent("pic.png")
        try writeRedPNG(file)
        for (source, tail) in ["![x](<\(file.path)>)"].flatMap({ [($0, ""), ($0, "\nafter")] }) {
            let e = try await loadedEditor(source + tail)
            e.textView.setSelectedRange(NSRange(location: 3, length: 0))   // reveals the source
            var drawn: NSRect?
            let draw = e.layoutManager.drawImage
            e.layoutManager.drawImage = { info, rect in drawn = rect; draw?(info, rect) }
            XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400)
            let lm = e.layoutManager
            let last = lm.glyphIndexForCharacter(at: (source as NSString).length - 1)
            let text = lm.lineFragmentUsedRect(forGlyphAt: last, effectiveRange: nil)
            XCTAssertGreaterThan(text.minY, 0, "the source must wrap for this test to mean anything")
            XCTAssertTrue(try XCTUnwrap(drawn).minY >= text.maxY + e.textView.textContainerOrigin.y)
        }
    }

    func testComposingAfterTheSourceKeepsTheImageInPlace() async throws {
        // Marked text (an IME, a dead key) is not styled until it is committed.
        let e = try await loadedEditor(String(repeating: "filler line\n", count: 60) + "![x](<\(shot.path)>)")
        e.textView.setSelectedRange(NSRange(location: e.textStorage.length, length: 0))
        var drawn: [CGFloat] = []
        let draw = e.layoutManager.drawImage
        e.layoutManager.drawImage = { info, rect in drawn.append(rect.minY); draw?(info, rect) }
        XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400)
        let before = drawn.last
        e.textView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(e.textView.hasMarkedText())
        XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400)
        XCTAssertEqual(drawn.last, before)
    }

    func testViewEndsRightBelowALastLineImage() async throws {
        // No blank stretch to scroll into: TextKit counts the reserved space only sometimes.
        func check(_ e: EditorViewController, _ label: String) throws {
            e.view.layoutSubtreeIfNeeded()
            e.layoutManager.ensureLayout(for: e.textContainer)
            let last = e.layoutManager.lineFragmentRect(forGlyphAt: e.layoutManager.numberOfGlyphs - 1, effectiveRange: nil)
            let pane = try XCTUnwrap(e.textView.enclosingScrollView).contentView.bounds.height
            let content = last.maxY + 2 * e.textView.textContainerInset.height
            XCTAssertTrue(e.textView.frame.height >= content - 1, "cut off, \(label)")
            XCTAssertTrue(e.textView.frame.height <= max(pane, content) + 1, "blank below, \(label)")
        }
        for filler in [0, 8, 12, 16, 24, 60] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled],
                                  backing: .buffered, defer: true)   // never ordered front
            window.isReleasedWhenClosed = false
            let e = EditorViewController()
            window.contentViewController = e
            window.setContentSize(NSSize(width: 900, height: 600))
            window.layoutIfNeeded()
            let loaded = expectation(description: "image loaded")
            let onLoad = e.images.onLoad
            e.images.onLoad = { url in onLoad?(url); loaded.fulfill() }
            e.load(String(repeating: "filler line\n", count: filler) + "![x](<\(shot.path)>)")
            await fulfillment(of: [loaded], timeout: 5)
            try check(e, "opened, filler \(filler)")
            guard filler > 0 else { continue }
            e.textView.setSelectedRange(NSRange(location: 3, length: 0))
            e.textView.insertText("abc", replacementRange: e.textView.selectedRange())
            try check(e, "typed, filler \(filler)")
            let undo = try XCTUnwrap(e.undoManager(for: e.textView))
            XCTAssertTrue(undo.canUndo)
            undo.undo()
            try check(e, "undone, filler \(filler)")
        }
    }

    // MARK: Helpers

    private func writeRedPNG(_ url: URL, width: Int = 400, height: Int = 200) throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }

    /// An editor laid out offscreen, after its one image arrived through the real background load.
    private func loadedEditor(_ text: String) async throws -> EditorViewController {
        let e = makeEditor("")
        e.view.layoutSubtreeIfNeeded()
        let loaded = expectation(description: "image loaded")
        let onLoad = e.images.onLoad
        e.images.onLoad = { url in onLoad?(url); loaded.fulfill() }
        e.load(text)
        await fulfillment(of: [loaded], timeout: 5)
        return e
    }

    /// Red pixels in the drawn editor text view (or `part` of it), in square points. With MDE_SNAPSHOT_DIR set, the
    /// render is also written there, for looking at.
    private func redArea(_ e: EditorViewController, in part: NSRect? = nil) throws -> CGFloat {
        let view = e.textView!
        view.appearance = NSAppearance(named: .aqua)
        e.view.layoutSubtreeIfNeeded()
        e.layoutManager.ensureLayout(for: e.textContainer)
        let area = part ?? view.bounds
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: area))
        view.cacheDisplay(in: area, to: rep)
        if let out = ProcessInfo.processInfo.environment["MDE_SNAPSHOT_DIR"] {
            let caret = view.selectedRange().location
            try rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: out).appendingPathComponent("bare-path-\(e.textStorage.length)-\(caret).png"))
        }
        let width = rep.pixelsWide, height = rep.pixelsHigh
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let image = try XCTUnwrap(rep.cgImage)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var red = 0
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i] > 204 && bytes[i + 1] < 90 && bytes[i + 2] < 90 { red += 1 }
        let scale = CGFloat(rep.pixelsWide) / area.width
        return CGFloat(red) / (scale * scale)
    }
}
