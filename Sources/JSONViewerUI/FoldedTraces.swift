import JSONViewerCore

extension LogModel {
    func traceLines(foldedInto entry: LogEntry) -> ArraySlice<LogEntry> {
        guard foldsTraces, !entry.isContinuation, let row = LogModel.rowIndex(of: entry.id, in: entries) else { return [] }
        return entries[(row + 1)...].prefix(while: \.isContinuation)
    }
}
