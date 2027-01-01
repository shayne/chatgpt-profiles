import SwiftUI

struct ThreadPicker: View {
    @State private var needsRelaunch: [String] = []
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [HeldThread] = []
    @State private var search = ""
    @State private var loading = true
    @State private var pending: HeldThread?
    @State private var released: HeldThread?
    @State private var error: String?

    private var visible: [HeldThread] {
        guard !search.isEmpty else { return rows }
        return rows.filter { thread in
            [thread.title, thread.project, thread.account, thread.id.uuidString].contains {
                $0.localizedCaseInsensitiveContains(search)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Release thread").font(.title3.bold())
                Spacer()
                if released == nil {
                    Button { Task { await refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh threads")
                    .disabled(loading || pending != nil)
                }
            }
            if let released {
                Text("“\(released.title)” is free to open.").lineLimit(2)
                Text("Open it in the other account, or click Retry if it’s already open.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("On this Mac, just open an idle thread in the other account. To pick it up remotely, release it here first.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                TextField("Search threads, projects or accounts", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focusEffectDisabled()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { thread in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(thread.title).fontWeight(.medium).lineLimit(1)
                                    Text([thread.account, thread.project].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .foregroundStyle(.secondary).font(.caption).lineLimit(1)
                                }
                                .help("\(thread.title)\n\(thread.id.uuidString.lowercased())")
                                Spacer()
                                if pending?.id == thread.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button("Release") { Task { await release(thread) } }
                                        .controlSize(.small)
                                        .disabled(loading || pending != nil || !thread.canRelease)
                                }
                            }.padding(.vertical, 9)
                            Divider()
                        }
                    }.padding(.horizontal, 2)
                }
                .frame(height: 230)
                .overlay {
                    if loading { ProgressView().controlSize(.small) }
                    else if visible.isEmpty && error == nil {
                        Text(search.isEmpty ? "No open threads found" : "No matching threads").foregroundStyle(.secondary)
                    }
                }
                if !needsRelaunch.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Relaunch ChatGPT once for these accounts").fontWeight(.medium)
                        Text(needsRelaunch.joined(separator: "\n"))
                        Text("When work finishes, quit each ChatGPT instance with ⌘Q and reopen it from ChatGPT Profiles.")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(pending != nil)
            }
        }
        .padding(20)
        .frame(width: 450)
        .interactiveDismissDisabled(pending != nil)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !loading && pending == nil && released == nil { Task { await refresh() } }
        }
    }

    private func refresh() async {
        loading = true
        defer { loading = false }
        error = nil
        var labels: [pid_t: String] = [:]
        do {
            let store = ProfileStore()
            for account in try store.accountRows() {
                if let app = store.runningApplication(for: account.profile) { labels[app.processIdentifier] = account.label }
            }
            let inventory = try await Task.detached { [labels] in try ThreadRelease().list(accounts: labels) }.value
            rows = inventory.rows
            needsRelaunch = inventory.needsRelaunch
        } catch {
            rows = []
            self.error = error.localizedDescription
        }
    }

    private func release(_ thread: HeldThread) async {
        guard pending == nil else { return }
        pending = thread
        defer { pending = nil }
        error = nil
        do {
            try await Task.detached { try await ThreadRelease().release(thread) }.value
            released = thread
        } catch {
            self.error = error.localizedDescription
        }
    }
}
