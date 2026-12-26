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
                Text("Reads the JSON or log at a web address. A curl command copied from a browser works too.")
            }
    }

    private func open() {
        do {
            let request = try WebRequest.read(address)
            Task { await tabs.open(request) }
        } catch {
            tabs.selected.fileError = error.localizedDescription
        }
    }
}
