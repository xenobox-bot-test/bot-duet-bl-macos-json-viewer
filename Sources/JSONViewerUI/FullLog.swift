import JSONViewerCore
import SwiftUI

extension LogModel {
    public var isFiltering: Bool {
        !levels.isEmpty || !keyword.isEmpty || !conditionText.isEmpty || hasTimeLimit || pattern != nil
            || !hiddenPatterns.isEmpty || baseline != nil
    }

    func showInFullLog(_ id: LogEntry.ID) async {
        guard isFiltering else { return }
        let filter = settings
        selection = id
        followedIdentifier = nil
        clearFilter()
        filterToReturnTo = filter
        await waitForFilter()
        reveal(id)
    }

    func identifiers(of id: LogEntry.ID) -> [LogIdentifier] {
        guard let row = LogModel.rowIndex(of: id, in: entries) else { return [] }
        return LogIdentifier.identifiers(in: entries[row])
    }

    func showLines(with identifier: String, from id: LogEntry.ID) async {
        let filter = filterToReturnTo ?? settings
        selection = id
        followedIdentifier = nil
        clearFilter()
        followedIdentifier = identifier
        keyword = identifier
        filterToReturnTo = filter
        await waitForFilter()
        reveal(id)
    }

    private func clearFilter() {
        levels = []
        keyword = ""
        conditionText = ""
        clearTimes()
        pattern = nil
        hiddenPatterns = []
        baseline = nil
    }

    func returnToFilter() {
        guard let filterToReturnTo else { return }
        self.filterToReturnTo = nil
        followedIdentifier = nil
        levels = filterToReturnTo.levels
        keyword = filterToReturnTo.keyword
        conditionText = filterToReturnTo.conditionText
        startTime = filterToReturnTo.startTime
        endTime = filterToReturnTo.endTime
        pattern = filterToReturnTo.pattern
        hiddenPatterns = filterToReturnTo.hiddenPatterns
        baseline = filterToReturnTo.baseline
    }
}

struct ReturnToFilterBar: View {
    let log: LogModel

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button(
                log.filterToReturnTo?.isFiltering == true ? "Back to Filter" : "Show All Lines",
                systemImage: "arrow.uturn.backward",
                action: log.returnToFilter
            )
            .fixedSize()
            Spacer()
        }
    }

    private var title: String {
        log.followedIdentifier.map { localized("Showing the lines with \($0)") } ?? localized("Showing the full log")
    }
}
