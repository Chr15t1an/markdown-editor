import AppKit
import XCTest
@testable import MarkdownCore
@testable import MarkdownEditor

/// An image file's bare path alone on a line draws the image, as `![alt](path)` does.
/// scripts/verify-image-paths.sh names these tests: rename one there too.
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

    // MARK: Which lines count

    func testBareForms() {
        func file(_ line: String) -> String? {
            ImageFile.barePathSource(line).flatMap { ImageCache.resolve($0, relativeTo: dir)?.path }
        }
        // Plain paths are literal: nothing is percent-decoded.
        XCTAssertEqual(file("/a/b c\u{202F}d.png"), "/a/b c\u{202F}d.png")
        XCTAssertEqual(file("/a/100%25 done.PNG"), "/a/100%25 done.PNG")
        XCTAssertEqual(file("/a/50% off.png"), "/a/50% off.png")
        XCTAssertEqual(file("/a#b?.png"), "/a#b?.png")
        XCTAssertEqual(file("  /a/b.png  "), "/a/b.png")
        XCTAssertEqual(file("~/x.jpg"), NSHomeDirectory() + "/x.jpg")
        // file:// URLs are decoded.
        XCTAssertEqual(file("file:///a/100%25%20done.png"), "/a/100% done.png")
        for line in ["pic.png", "./pic.png", "img/pic.png", "~bob/x.png", "/a/notes.txt", "/a/b", "/", "~",
                     "see /a/b.png", "/a/b.png and more", "https://example.com/p.png", "http://example.com/p.png",
                     "//example.com/p.png", "file://host/p.png", "data:image/png;base64,AA.png"] {
            XCTAssertNil(ImageFile.barePathSource(line), line)
        }
    }

    // MARK: What is drawn

    func testBarePathOnLastLineDrawsItsPixels() async throws {
        // His note's shape: a text line, then the path, no trailing newline. The long note also
        // needs the text view to grow, or the image is cut off at its bottom.
        for filler in [0, 60] {
            let before = String(repeating: "filler line\n", count: filler) + "text above\n"
            let e = try await loadedEditor(before + shot.path)
            XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400, "filler \(filler)")
            // The caret after the path (where a paste leaves it) keeps the height of a text line.
            e.textView.setSelectedRange(NSRange(location: e.textStorage.length, length: 0))
            var count = 0
            let caret = e.layoutManager.rectArray(forCharacterRange: e.textView.selectedRange(),
                                                  withinSelectedCharacterRange: e.textView.selectedRange(),
                                                  in: e.textContainer, rectCount: &count)
            XCTAssertEqual(count, 1)
            XCTAssertLessThan(try XCTUnwrap(caret)[0].height, 40)
            XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400, "caret on, filler \(filler)")
        }
    }

    func testMarkdownImageOnLastLineDrawsItsPixels() async throws {
        let e = try await loadedEditor(String(repeating: "filler line\n", count: 60) + "![x](<\(shot.path)>)")
        XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400)
    }

    func testCaretOnTheLineShowsThePath() async throws {
        // `_x_` would be emphasis in prose; a drawn path is literal text in one font.
        let odd = dir.appendingPathComponent("a _x_ b.png")
        try writeRedPNG(odd)
        let before = "text above\n"
        let e = try await loadedEditor(before + odd.path + "\nafter\n")
        let path = NSRange(location: (before as NSString).length, length: (odd.path as NSString).length)
        func hidden() -> Set<Bool> {
            e.layoutManager.ensureLayout(for: e.textContainer)
            return Set((path.location..<NSMaxRange(path)).map {
                MarkerHidingLayoutDelegate.isHiddenGlyph(e.layoutManager, character: $0)
            })
        }
        e.textView.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(hidden(), [true])
        e.textView.setSelectedRange(NSRange(location: path.location + 3, length: 0))
        XCTAssertEqual(hidden(), [false])
        e.textStorage.enumerateAttribute(.font, in: path) { font, _, _ in
            XCTAssertEqual(font as? NSFont, e.theme.bodyFont)
        }
    }

    func testWrappedSourceIsNotOverprinted() async throws {
        let deep = dir.appendingPathComponent(String(repeating: "long folder name/", count: 8), isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let file = deep.appendingPathComponent("pic.png")
        try writeRedPNG(file)
        for (source, tail) in [file.path, "![x](<\(file.path)>)"].flatMap({ [($0, ""), ($0, "\nafter")] }) {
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

    func testRedrawingOnlyTheImagePartDrawsIt() async throws {
        // Scrolling redraws strips. One that holds none of the line's text must still get the image.
        let e = try await loadedEditor(String(repeating: "filler line\n", count: 60) + shot.path)
        XCTAssertEqual(try redArea(e), 400 * 200, accuracy: 400)
        let view = e.textView!
        let line = e.layoutManager.lineFragmentUsedRect(
            forGlyphAt: e.layoutManager.numberOfGlyphs - 1, effectiveRange: nil)
        let strip = NSRect(x: 0, y: line.maxY + view.textContainerOrigin.y + 100, width: view.bounds.width, height: 50)
        XCTAssertEqual(try redArea(e, in: strip), 400 * 50, accuracy: 400)
    }

    // MARK: What stays text

    func testOtherLinesStayPlainText() {
        let path = shot.path
        // (note, sources the editor may be asked to size): a missing file is looked for once.
        let notes: [(String, Int)] = [
            (dir.path + "/nope.png", 1),
            (dir.path + "/notes.txt", 0),
            ("https://example.com/p.png", 0),
            ("http://example.com/p.png", 0),
            ("see \(path) here", 0),
            ("```\n\(path)\n```", 0),
            ("- \(path)", 0),
            ("> \(path)", 0),
        ]
        for (note, asked) in notes {
            let e = makeEditor("")
            var sources: [String] = []
            let spacing = e.styler.imageSpacing
            e.styler.imageSpacing = { info in sources.append(info.source); return spacing(info) }
            e.images.preload(shot)   // so a wrong match would draw at once
            e.load(note + "\nafter\n")
            XCTAssertEqual(sources.count, asked, note)
            XCTAssertTrue(sources.allSatisfy { $0.hasPrefix("file:///") }, note)
            let all = NSRange(location: 0, length: e.textStorage.length)
            e.textStorage.enumerateAttribute(.mdImage, in: all) { value, _, _ in XCTAssertNil(value, note) }
            e.textStorage.enumerateAttribute(.paragraphStyle, in: all) { value, _, _ in
                XCTAssertEqual((value as? NSParagraphStyle)?.paragraphSpacing, 0, note)
            }
        }
    }

    // MARK: File, performance, width

    func testPreviewLeavesTheFileUnchanged() async throws {
        let note = dir.appendingPathComponent("note.md")
        let bytes = Data(("text above\n" + shot.path).utf8)
        try bytes.write(to: note)
        let e = makeEditor("")
        let session = FileSession(editor: e)
        let loaded = expectation(description: "image loaded")
        let onLoad = e.images.onLoad
        e.images.onLoad = { url in onLoad?(url); loaded.fulfill() }
        XCTAssertTrue(session.open(note))
        await fulfillment(of: [loaded], timeout: 5)
        XCTAssertGreaterThan(try redArea(e), 0)
        XCTAssertEqual(Data(e.text.utf8), bytes)
        XCTAssertTrue(session.save())
        session.close()
        XCTAssertEqual(try Data(contentsOf: note), bytes)
    }

    func testTypingElsewhereDoesNotLookAtTheImage() async throws {
        let e = try await loadedEditor("text above\n" + shot.path)
        var asked = 0
        let spacing = e.styler.imageSpacing
        e.styler.imageSpacing = { info in asked += 1; return spacing(info) }
        e.textView.setSelectedRange(NSRange(location: 4, length: 0))
        for _ in 0..<20 { e.textView.insertText("a", replacementRange: e.textView.selectedRange()) }
        XCTAssertEqual(asked, 0)
        XCTAssertNotNil(e.textStorage.attribute(.mdImage, at: e.textStorage.length - 1, effectiveRange: nil))
    }

    func testNarrowerColumnRefitsTheImage() async throws {
        let wide = dir.appendingPathComponent("wide.png")
        try writeRedPNG(wide, width: 1600, height: 400)
        let e = try await loadedEditor(wide.path + "\n")
        func spacing() -> CGFloat {
            (e.textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0
        }
        let before = spacing()
        e.view.frame = NSRect(x: 0, y: 0, width: 450, height: 600)
        e.view.layoutSubtreeIfNeeded()
        XCTAssertLessThan(spacing(), before)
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
