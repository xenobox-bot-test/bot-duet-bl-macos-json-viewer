import SwiftUI

struct SavedFilterItems: View {
    private static let nearbyLineCounts = [0, 1, 3, 5, 10, 20]

    let log: LogModel
    let savedFilters: SavedFilters
    var otherLogs: [DocumentModel] = []
    var onFollow: (() -> Void)?
    let onSave: () -> Void

    var body: some View {
        ForEach(savedFilters.filters) { filter in
            Toggle(filter.name, isOn: Binding(
                get: { log.isApplying(filter) },
                set: { $0 ? log.apply(filter) : log.clearFilter() }
            ))
        }
        if !savedFilters.filters.isEmpty {
            Divider()
        }
        Button("Save Current Filter…", action: onSave)
            .disabled(!log.canSaveFilter)
        if !savedFilters.filters.isEmpty {
            Menu("Delete") {
                ForEach(savedFilters.filters) { filter in
                    Button(filter.name) { savedFilters.remove(filter) }
                }
            }
        }
        Divider()
        Button("Color the Keyword Instead", action: log.highlightKeyword)
            .disabled(log.keyword.isEmpty)
        if let onFollow {
            Button("Wait for the Keyword to Appear") {
                log.awaitKeyword()
                onFollow()
            }
            .disabled(log.keyword.allSatisfy(\.isWhitespace))
        }
        Menu("Lines Around Matches") {
            ForEach(Self.nearbyLineCounts, id: \.self) { count in
                Toggle(count == 0 ? localized("None") : "\(count)", isOn: Binding(
                    get: { log.nearbyLines == count },
                    set: { _ in log.nearbyLines = count }
                ))
            }
        }
        Toggle("Fold Stack Traces", isOn: Binding(get: { log.foldsTraces }, set: { log.foldsTraces = $0 }))
        if !otherLogs.isEmpty { LogBaselineMenu(log: log, otherLogs: otherLogs) }
    }
}

struct SavedFilterMenu: View {
    let log: LogModel
    let savedFilters: SavedFilters
    var otherLogs: [DocumentModel] = []
    var onFollow: (() -> Void)?
    @State private var isNaming = false
    @State private var name = ""

    var body: some View {
        Menu("Filters", systemImage: "line.3.horizontal.decrease.circle") {
            SavedFilterItems(log: log, savedFilters: savedFilters, otherLogs: otherLogs, onFollow: onFollow) {
                name = log.suggestedFilterName
                isNaming = true
            }
        }
        .fixedSize()
        .help("Use or save a combination of levels, keyword and condition")
        .alert("Save Filter", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Save") { savedFilters.save(log.filterToSave(named: name)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The levels, keyword and condition are saved. A saved filter with the same name is replaced.")
        }
    }
}
