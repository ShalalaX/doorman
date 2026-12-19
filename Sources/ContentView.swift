import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var store: Store
    var chooseFile: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.items.isEmpty { empty } else { list }
            if !store.unreadableFolders.isEmpty { folderWarning }
            if let notice = store.notice { NoticeView(notice: notice) }
            Divider()
            footer
        }
        .frame(width: 360)
        .animation(.snappy(duration: 0.2), value: store.expandedID)
        .animation(.snappy(duration: 0.2), value: store.items)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(store.items.count == 1 ? "macOS is blocking 1 item" : "macOS is blocking \(store.items.count) items")
                .font(.headline)
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(store.items) { ItemRow(store: store, item: $0) }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "door.left.hand.closed").font(.system(size: 30)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(store.hasScanned ? "Nothing is blocked" : "Checking your downloads…").font(.headline)
            Text("When macOS blocks an app or installer in Downloads or Applications, you can approve it here.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 28).padding(.vertical, 24)
    }

    private var folderWarning: some View {
        let names = store.unreadableFolders.map(\.lastPathComponent).formatted(.list(type: .and))
        return NoticeView(notice: Notice(kind: .problem, text: "Doorman isn’t allowed to look in \(names), so blocked items there won’t show up.",
                                         settingsPane: Notice.filesAndFolders))
    }

    private var footer: some View {
        HStack {
            Button("Choose File…", action: chooseFile)
            Spacer()
            Menu {
                LoginToggle(store: store)
                Divider()
                Button("Quit Doorman") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: {
                Label("Options", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .disabled(store.busyID != nil)
    }
}

private struct LoginToggle: View {
    var store: Store
    @State private var isOn = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle("Open at Login", isOn: Binding(get: { isOn }, set: { wanted in
            do {
                if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                store.notice = Notice(kind: .problem, text: "Couldn’t change Open at Login. \(error.localizedDescription)")
            }
            isOn = SMAppService.mainApp.status == .enabled
        }))
    }
}

private struct NoticeView: View {
    var notice: Notice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: notice.kind == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(notice.kind == .success ? .green : .orange)
                .accessibilityLabel(notice.kind == .success ? "Done" : "Problem")
            VStack(alignment: .leading, spacing: 6) {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
                if let pane = notice.settingsPane, let url = URL(string: pane) {
                    Button("Open System Settings") { NSWorkspace.shared.open(url) }.controlSize(.small)
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.bottom, 12)
    }
}

private struct ItemRow: View {
    var store: Store
    var item: Item
    private var isExpanded: Bool { store.expandedID == item.id }
    private var isBusy: Bool { store.busyID == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { store.expandedID = isExpanded ? nil : item.id } label: { summary }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Hides details" : "Shows details")
            if isExpanded { details }
        }
        .padding(8)
        .background(isExpanded ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10))
        .disabled(store.busyID != nil)
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.id)).resizable().frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(explanation.title).font(.callout).foregroundStyle(item.canApprove ? Color.secondary : .red).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0)).accessibilityHidden(true)
        }
        .contentShape(.rect)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(explanation.detail).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 3) {
                if let origin { fact("From", origin) }
                if let date = item.quarantine?.date { fact("Added", date.formatted(date: .abbreviated, time: .shortened)) }
                fact("In", (item.url.deletingLastPathComponent().path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
            }
            HStack {
                if item.canApprove {
                    Button("Approve & Open") { Task { await store.approve(item, thenOpen: true) } }
                        .buttonStyle(.borderedProminent)
                    Button("Approve") { Task { await store.approve(item, thenOpen: false) } }
                } else {
                    Button("Move to Trash") { Task { await store.moveToTrash(item) } }
                }
                if isBusy { ProgressView().controlSize(.small) }
                Spacer()
                Menu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    Button("Hide from List") { store.hide(item) }
                    if item.canApprove { Button("Move to Trash") { Task { await store.moveToTrash(item) } } }
                } label: {
                    Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
        .font(.callout)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(value)
        }
    }

    private var origin: String? {
        switch (item.source, item.quarantine?.agent) {
        case let (source?, agent?): "\(source), using \(agent)"
        case let (source?, nil): source
        case let (nil, agent?): agent
        case (nil, nil): nil
        }
    }

    private var explanation: (title: String, detail: String) {
        let kind = item.isInstaller ? "installer" : "app"
        switch item.verdict {
        case .notBlocked:
            return ("Not blocked", "You can open this normally.")
        case .needsApproval(.unknownDeveloper(let claimedName, let filesMismatch)):
            var detail = "macOS can’t tell who made this \(kind). Only approve it if you trust where you got it."
            if let claimedName { detail += " It says it’s from “\(claimedName)”, but Apple hasn’t confirmed that." }
            if filesMismatch { detail += " Its files also don’t match its signature. That’s common in homemade apps, but it can mean someone changed it." }
            return ("Unknown developer", detail)
        case .needsApproval(.notNotarized(let developer)):
            return ("Not checked by Apple", "This \(kind) is signed by \(developer), but Apple hasn’t checked it for malware. Only approve it if you trust them.")
        case .refused(.tampered(let developer)):
            return ("Changed since it was signed", "Its files no longer match the signature from \(developer), so someone may have altered it. Delete it and download a new copy from the developer.")
        case .refused(.revoked):
            return ("Signature revoked", "Its signature has been revoked, often because of malware. Doorman won’t approve it.")
        case .refused(.cannotRunUnsigned):
            return ("Can’t run on this Mac", "Macs with Apple silicon only run signed apps, and this one has no signature. Approving it wouldn’t help. Ask the developer for a newer version.")
        case .refused(.unverifiable(let message)):
            return ("Couldn’t be checked", "Doorman won’t approve what it can’t check. \(message)")
        }
    }
}
