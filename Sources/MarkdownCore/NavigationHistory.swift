import Foundation

/// The files a window has shown, oldest first, with a cursor: what Back and Forward step through.
/// Holds at most `limit` entries; visiting a new file after going back drops the forward entries
/// (as a browser does).
public struct NavigationHistory: Equatable, Sendable {
    public static let defaultLimit = 10

    public let limit: Int
    public private(set) var entries: [URL] = []
    /// Index of the file on screen in `entries`; meaningless while `entries` is empty.
    public private(set) var index = 0
    /// True when the current entry was reached by stepping the file list with the keyboard: the
    /// next such step replaces it, so arrowing down a long folder costs one entry, not ten.
    private var currentIsTransient = false

    public init(limit: Int = NavigationHistory.defaultLimit) {
        self.limit = max(limit, 1)
    }

    public var current: URL? { entries.indices.contains(index) ? entries[index] : nil }
    public var backTarget: URL? { index > 0 && !entries.isEmpty ? entries[index - 1] : nil }
    public var forwardTarget: URL? { index + 1 < entries.count ? entries[index + 1] : nil }
    public var canGoBack: Bool { backTarget != nil }
    public var canGoForward: Bool { forwardTarget != nil }

    /// A file was opened (not by Back/Forward). `transient` = by an arrow key in the file list.
    public mutating func visit(_ url: URL, transient: Bool = false) {
        let url = url.standardizedFileURL
        if url == current {
            if !transient { currentIsTransient = false }
            return
        }
        if entries.isEmpty {
            entries = [url]
            index = 0
        } else {
            entries.removeSubrange((index + 1)...)
            if transient && currentIsTransient {
                entries[index] = url
            } else {
                entries.append(url)
                index += 1
            }
            if index > 0, entries[index - 1] == url {   // arrowed back onto the entry before: no A, A
                entries.remove(at: index)
                index -= 1
            }
        }
        currentIsTransient = transient
        if entries.count > limit {
            let extra = entries.count - limit
            entries.removeFirst(extra)
            index -= extra
        }
    }

    /// Back (`-1`) or Forward (`+1`) landed on its target.
    public mutating func step(_ delta: Int) {
        let target = index + delta
        guard entries.indices.contains(target) else { return }
        index = target
        currentIsTransient = false
    }

    /// The file on screen was renamed or moved: its entry follows it.
    public mutating func replaceCurrent(with url: URL) {
        guard current != nil else { return }
        entries[index] = url.standardizedFileURL
        collapseDuplicatesAroundCurrent()
    }

    /// Forgets `url` (deleted, or no longer openable) wherever it is except under the cursor.
    public mutating func remove(_ url: URL) {
        let url = url.standardizedFileURL
        var i = entries.count - 1
        while i >= 0 {
            if entries[i] == url, i != index {
                entries.remove(at: i)
                if i < index { index -= 1 }
            }
            i -= 1
        }
        collapseDuplicatesAroundCurrent()
    }

    /// The entry under the cursor is gone from disk and no longer on screen: it is dropped, and the
    /// cursor rests on the entry before it (which is not on screen either; the window knows that).
    public mutating func removeCurrent() {
        guard current != nil else { return }
        entries.remove(at: index)
        index = max(index - 1, 0)
        currentIsTransient = false
        collapseDuplicatesAroundCurrent()
    }

    private mutating func collapseDuplicatesAroundCurrent() {
        if index + 1 < entries.count, entries[index + 1] == entries[index] { entries.remove(at: index + 1) }
        if index > 0, entries[index - 1] == entries[index] {
            entries.remove(at: index - 1)
            index -= 1
        }
    }
}
