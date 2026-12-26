import SwiftUI

struct CompareMenu: View {
    let model: DocumentModel
    let tabs: DocumentTabs?
    let onChooseFile: () -> Void

    var body: some View {
        Menu("Compare With", systemImage: "arrow.left.arrow.right") {
            Button("File…", action: onChooseFile)
            Button("Clipboard") {
                let text = Clipboard.text()
                Task { await model.compare(withPasted: text) }
            }
            if model.previousVersion != nil {
                Button("Version Before Reload") { Task { await model.compareWithPreviousVersion() } }
            }
            if let others = tabs?.comparable(with: model), !others.isEmpty {
                Section("Open Tabs") {
                    ForEach(others) { other in
                        Button(other.title) {
                            Task { await model.compare(with: other) }
                        }
                    }
                }
            }
        }
        .fixedSize()
    }
}
