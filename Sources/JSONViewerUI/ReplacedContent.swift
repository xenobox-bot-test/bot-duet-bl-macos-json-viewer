import JSONViewerCore

struct ReplacedContent: Sendable {
    private static let delay = Duration.seconds(1)

    var value: JSONValue?
    var outline: TreeOutline?
    var entries: [LogEntry]?
    var diff: JSONDiff?
    var changes: [JSONChange]?

    func releaseInBackground() {
        guard value != nil || entries != nil || diff != nil || changes != nil else { return }
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: Self.delay)
            withExtendedLifetime(self) {}
        }
    }
}

extension ReplacedContent {
    init(_ content: ParsedContent) {
        self.init(value: content.value, outline: content.outline, entries: content.entries)
    }
}
