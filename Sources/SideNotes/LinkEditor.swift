import SwiftUI

/// Small form for adding, changing or removing a link
struct LinkEditor: View {
    let target: LinkTarget
    let save: (URL) -> Void
    let remove: () -> Void
    @State private var address: String
    @FocusState private var focused: Bool

    init(target: LinkTarget, save: @escaping (URL) -> Void, remove: @escaping () -> Void) {
        self.target = target
        self.save = save
        self.remove = remove
        _address = State(initialValue: target.url?.absoluteString ?? "")
    }

    private var url: URL? { SmartLink.manualURL(from: address) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(target.url == nil ? "Add Link" : "Edit Link").font(.headline)
            if !target.text.isEmpty {
                Text("“\(target.text)”").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            TextField("example.com", text: $address)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { if let url { save(url) } }
            HStack {
                if target.url != nil { Button("Remove Link", role: .destructive, action: remove) }
                Spacer()
                Button(target.url == nil ? "Add" : "Save") { if let url { save(url) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(url == nil)
            }
        }
        .padding(14)
        .frame(width: 250)
        .onAppear { focused = true }
    }
}
