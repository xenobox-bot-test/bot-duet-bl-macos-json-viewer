import JSONViewerCore
import SwiftUI

extension LogModel {
    public var isFiltering: Bool {
        !levels.isEmpty || !keyword.isEmpty || !conditionText.isEmpty || hasTimeLimit || pattern != nil
    }

    func showInFullLog(_ id: LogEntry.ID) async {
        guard isFiltering else { return }
        let filter = settings
        selection = id
        levels = []
        keyword = ""
        conditionText = ""
        clearTimes()
        pattern = nil
        filterToReturnTo = filter
        await waitForFilter()
        reveal(id)
    }

    func returnToFilter() {
        guard let filterToReturnTo else { return }
        self.filterToReturnTo = nil
        levels = filterToReturnTo.levels
        keyword = filterToReturnTo.keyword
        conditionText = filterToReturnTo.conditionText
        startTime = filterToReturnTo.startTime
        endTime = filterToReturnTo.endTime
        pattern = filterToReturnTo.pattern
    }
}

struct ReturnToFilterBar: View {
    let log: LogModel

    var body: some View {
        HStack(spacing: 6) {
            Text("Showing the full log")
                .foregroundStyle(.secondary)
            Button("Back to Filter", systemImage: "arrow.uturn.backward", action: log.returnToFilter)
            Spacer()
        }
    }
}
