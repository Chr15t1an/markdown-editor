import AppKit
import XCTest
@testable import MarkdownCore
@testable import MarkdownEditor

/// Back / Forward: the history model, and the window stepping through it.
@MainActor
final class NavigationHistoryTests: XCTestCase {
    var dir: URL!
    var other: URL!
    let defaults = UserDefaults.standard

    override func setUp() async throws {
        dir = try fixtureDirectory("history")
        other = try fixtureDirectory("history-other")
        for name in ["a", "b", "c", "d"] {
            try "\(name)\n".write(to: dir.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
        }
        try "o\n".write(to: other.appendingPathComponent("o.md"), atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws {
        defaults.removeObject(forKey: MainWindowController.lastFolderKey)
        defaults.removeObject(forKey: MainWindowController.lastFileKey)
        if let dir { try? FileManager.default.removeItem(at: dir) }
        if let other { try? FileManager.default.removeItem(at: other) }
    }

    private func url(_ name: String) -> URL { dir.appendingPathComponent(name).standardizedFileURL }
    private func u(_ n: Int) -> URL { URL(fileURLWithPath: "/tmp/h/\(n).md") }
    private func names(_ h: NavigationHistory) -> [String] { h.entries.map(\.lastPathComponent) }

    // MARK: The model

    func testVisitsAppendAndBackForwardStep() {
        var h = NavigationHistory()
        XCTAssertFalse(h.canGoBack)
        h.visit(u(1)); h.visit(u(2)); h.visit(u(3))
        XCTAssertEqual(h.backTarget, u(2))
        XCTAssertNil(h.forwardTarget)
        h.step(-1)
        XCTAssertEqual(h.current, u(2))
        XCTAssertEqual(h.forwardTarget, u(3))
        h.step(1)
        XCTAssertEqual(h.current, u(3))
        h.step(1)
        XCTAssertEqual(h.current, u(3), "no step past the end")
    }

    func testVisitingTheCurrentFileAddsNothing() {
        var h = NavigationHistory()
        h.visit(u(1)); h.visit(u(1))
        XCTAssertEqual(h.entries.count, 1)
    }

    func testVisitAfterBackDropsTheForwardEntries() {
        var h = NavigationHistory()
        h.visit(u(1)); h.visit(u(2)); h.visit(u(3))
        h.step(-1); h.step(-1)
        h.visit(u(4))
        XCTAssertEqual(names(h), ["1.md", "4.md"])
        XCTAssertFalse(h.canGoForward)
    }

    func testKeepsTheLastTen() {
        var h = NavigationHistory()
        for n in 1...13 { h.visit(u(n)) }
        XCTAssertEqual(h.entries.count, 10)
        XCTAssertEqual(h.entries.first, u(4))
        XCTAssertEqual(h.current, u(13))
        for _ in 0..<20 { h.step(-1) }
        XCTAssertEqual(h.current, u(4))
    }

    func testArrowingThroughTheListCostsOneEntry() {
        var h = NavigationHistory()
        h.visit(u(1))
        for n in 2...8 { h.visit(u(n), transient: true) }
        XCTAssertEqual(names(h), ["1.md", "8.md"])
        h.visit(u(9))
        XCTAssertEqual(names(h), ["1.md", "8.md", "9.md"])
        h.visit(u(10), transient: true)
        XCTAssertEqual(names(h), ["1.md", "8.md", "9.md", "10.md"], "a click is never replaced by an arrow")
    }

    func testArrowingBackOntoTheEntryBeforeLeavesNoDuplicate() {
        var h = NavigationHistory()
        h.visit(u(1))
        h.visit(u(2), transient: true)
        h.visit(u(1), transient: true)
        XCTAssertEqual(names(h), ["1.md"])
        XCTAssertEqual(h.current, u(1))
    }

    func testReplaceAndRemove() {
        var h = NavigationHistory()
        h.visit(u(1)); h.visit(u(2)); h.visit(u(3))
        h.replaceCurrent(with: u(9))
        XCTAssertEqual(names(h), ["1.md", "2.md", "9.md"])
        h.remove(u(1))
        XCTAssertEqual(names(h), ["2.md", "9.md"])
        XCTAssertEqual(h.current, u(9))
        h.removeCurrent()
        XCTAssertEqual(h.current, u(2))
    }

    // MARK: The window

    func testBackReturnsToTheNoteBeforeAnAccidentalClick() {
        let c = MainWindowController()
        c.open(dir)
        XCTAssertFalse(c.canGoBack)
        c.open(url("a.md"))
        XCTAssertFalse(c.canGoBack)
        c.sidebar.reveal(url("b.md"))
        c.sidebar.onSelectFile?(url("b.md"))
        XCTAssertTrue(c.canGoBack)
        XCTAssertTrue(c.navigationControl.isEnabled(forSegment: 0))
        XCTAssertFalse(c.navigationControl.isEnabled(forSegment: 1))

        c.goBack(nil)
        XCTAssertEqual(c.session.currentURL, url("a.md"))
        XCTAssertEqual(c.sidebar.selectedFile, url("a.md"))
        XCTAssertFalse(c.canGoBack)
        XCTAssertTrue(c.canGoForward)
        XCTAssertEqual(c.history.entries.count, 2, "going back is not a visit")

        c.goForward(nil)
        XCTAssertEqual(c.session.currentURL, url("b.md"))
        XCTAssertFalse(c.canGoForward)
        c.session.close()
    }

    func testBackSavesTheNoteItLeaves() throws {
        let c = MainWindowController()
        c.open(url("a.md"))
        c.open(url("b.md"))
        let tv = c.editor.textView!
        tv.insertText("more", replacementRange: NSRange(location: (c.editor.text as NSString).length, length: 0))
        c.goBack(nil)
        XCTAssertEqual(try String(contentsOf: url("b.md"), encoding: .utf8), "b\nmore")
        c.session.close()
    }

    func testBackCrossesFolders() {
        let c = MainWindowController()
        c.open(url("a.md"))
        let o = other.appendingPathComponent("o.md").standardizedFileURL
        c.open(o)
        XCTAssertEqual(c.folder?.standardizedFileURL.path, other.standardizedFileURL.path)
        c.goBack(nil)
        XCTAssertEqual(c.folder?.standardizedFileURL.path, dir.standardizedFileURL.path)
        XCTAssertEqual(c.session.currentURL, url("a.md"))
        c.goForward(nil)
        XCTAssertEqual(c.session.currentURL, o)
        c.session.close()
    }

    func testBackAfterAFolderSwitchReturnsToTheLastNote() {
        let c = MainWindowController()
        c.open(url("a.md"))
        c.open(url("b.md"))
        c.open(other)   // a folder alone: nothing on screen
        XCTAssertNil(c.session.currentURL)
        XCTAssertTrue(c.canGoBack)
        c.goBack(nil)
        XCTAssertEqual(c.session.currentURL, url("b.md"))
        c.goBack(nil)
        XCTAssertEqual(c.session.currentURL, url("a.md"))
        c.session.close()
    }

    func testBackSkipsADeletedNote() throws {
        let c = MainWindowController()
        c.open(url("a.md"))
        c.open(url("b.md"))
        c.open(url("c.md"))
        try FileManager.default.removeItem(at: url("b.md"))
        c.goBack(nil)
        XCTAssertEqual(c.session.currentURL, url("a.md"))
        XCTAssertEqual(c.history.entries.map(\.lastPathComponent), ["a.md", "c.md"])
        c.session.close()
    }

    func testImagesAreInTheHistory() throws {
        try writeTestImage(url("pic.png"), width: 4, height: 4)
        let c = MainWindowController()
        c.open(url("a.md"))
        c.open(url("pic.png"))
        c.goBack(nil)
        XCTAssertEqual(c.session.currentURL, url("a.md"))
        c.goForward(nil)
        XCTAssertEqual(c.viewedImage, url("pic.png"))
        XCTAssertNil(c.session.currentURL)
    }

    func testAMovedNoteStaysReachable() throws {
        let c = MainWindowController()
        c.open(url("a.md"))
        c.open(url("b.md"))
        let sub = dir.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        XCTAssertTrue(c.moveOpenFile(to: sub))
        c.goBack(nil)
        XCTAssertEqual(c.session.currentURL, url("a.md"))
        c.goForward(nil)
        XCTAssertEqual(c.session.currentURL, url("sub/b.md"))
        c.session.close()
    }

    func testTheViewMenuHasBackAndForward() {
        let c = MainWindowController()
        let back = MainMenu.item("Back", #selector(NavigationActions.goBack(_:)), "[")
        XCTAssertFalse(c.validateMenuItem(back))
        c.open(url("a.md"))
        c.open(url("b.md"))
        XCTAssertTrue(c.validateMenuItem(back))
        XCTAssertFalse(c.validateMenuItem(MainMenu.item("Forward", #selector(NavigationActions.goForward(_:)), "]")))
        c.session.close()
    }
}
