import SwiftUI

struct AddressAlert: ViewModifier {
    let tabs: DocumentTabs
    @State private var address = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: tabs.isAskingForAddress) { _, isAsking in
                if isAsking { address = WebDocument.suggestedAddress(in: Clipboard.text()) }
            }
            .alert("Open Address", isPresented: Binding(
                get: { tabs.isAskingForAddress },
                set: { tabs.isAskingForAddress = $0 }
            )) {
                TextField("https://api.example.com/users", text: $address)
                Button("Open", action: open)
                    .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Reads the JSON or log at a web address")
            }
    }

    private func open() {
        guard let url = WebDocument.url(from: address) else {
            tabs.selected.fileError = "\(address): This is not a web address"
            return
        }
        Task { await tabs.open(url) }
    }
}
