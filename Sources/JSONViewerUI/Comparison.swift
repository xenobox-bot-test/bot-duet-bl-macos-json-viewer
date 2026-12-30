import Foundation
import JSONViewerCore
import Observation

enum ComparisonSource: Sendable {
    case value(JSONValue)
    case entries([LogEntry])

    var root: JSONValue {
        switch self {
        case .value(let value):
            return value
        case .entries(let entries):
            return ViewerDocument.lines(entries.map(\.record)).rootValue
        }
    }

    func releaseInBackground() {
        switch self {
        case .value(let value):
            ReplacedContent(value: value).releaseInBackground()
        case .entries(let entries):
            ReplacedContent(entries: entries).releaseInBackground()
        }
    }
}

@MainActor
@Observable
final class Comparison {
    let title: String
    let other: JSONValue
    var matchesByID: Bool

    private(set) var hiddenKinds: Set<JSONChange.Kind> = []
    private(set) var listRevision = 0
    var ignoredKeys: [String] = [] {
        didSet {
            guard ignoredKeys != oldValue else { return }
            updateVisibleChanges()
        }
    }
    var filterText = "" {
        didSet {
            guard filterText != oldValue else { return }
            updateVisibleChanges(after: .milliseconds(80))
        }
    }

    @ObservationIgnored private(set) var diff: JSONDiff
    @ObservationIgnored private(set) var visibleChanges: [JSONChange]
    @ObservationIgnored private var filterTask: Task<Void, Never>?

    init(title: String, other: JSONValue, diff: JSONDiff, matchesByID: Bool = false) {
        self.title = title
        self.other = other
        self.matchesByID = matchesByID
        self.diff = diff
        visibleChanges = diff.changes
    }

    func show(_ diff: JSONDiff) {
        ReplacedContent(diff: self.diff).releaseInBackground()
        self.diff = diff
        updateVisibleChanges()
    }

    func setHidden(_ isHidden: Bool, _ kind: JSONChange.Kind) {
        if isHidden {
            hiddenKinds.insert(kind)
        } else {
            hiddenKinds.remove(kind)
        }
        updateVisibleChanges()
    }

    func waitForFilter() async {
        await filterTask?.value
    }

    func releaseInBackground() {
        filterTask?.cancel()
        ReplacedContent(value: other, diff: diff, changes: visibleChanges).releaseInBackground()
    }

    func changesText() async -> String {
        let changes = visibleChanges
        return await Task.detached { JSONDiff.text(of: changes) }.value
    }

    func changesMarkdown() async -> String {
        let changes = visibleChanges
        return await Task.detached { JSONDiff.markdown(of: changes) }.value
    }

    private func updateVisibleChanges(after delay: Duration = .zero) {
        filterTask?.cancel()
        let diff = diff
        let hiddenKinds = hiddenKinds
        let ignoredKeys = Set(ignoredKeys)
        let query = filterText
        filterTask = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let changes = await Task.detached {
                diff.changes(hiding: hiddenKinds, ignoring: ignoredKeys, containing: query)
            }.value
            guard !Task.isCancelled, let self else { return }
            ReplacedContent(changes: visibleChanges).releaseInBackground()
            visibleChanges = changes
            listRevision += 1
        }
    }
}

enum ComparisonError: LocalizedError {
    case unreadable(JSONParseError?)

    var errorDescription: String? {
        switch self {
        case .unreadable(let error?):
            return error.localizedDescription
        case .unreadable(nil):
            return localized("There is nothing in it to compare")
        }
    }
}
