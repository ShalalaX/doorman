import AppKit
import LocalAuthentication
import Observation
import os

struct Notice: Equatable {
    enum Kind { case success, problem }
    var kind: Kind
    var text: String
    var settingsPane: String?

    static let appManagement = "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
    static let filesAndFolders = "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
}

@Observable final class Store {
    private(set) var items: [Item] = []
    private(set) var unreadableFolders: [URL] = []
    private(set) var hasScanned = false
    private(set) var busyID: Item.ID?
    var expandedID: Item.ID?
    var notice: Notice?

    /// Items the user chose by hand, which may be outside the watched folders.
    private var picked: Set<URL> = []
    private var known: [URL: Item] = [:]
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? [])
    /// Paths whose remembered result is out of date. Applied when the next scan starts.
    private var changedPaths: Set<String> = []
    private var everythingChanged = false
    private var isScanning = false
    private var needsScan = false
    private let log = Logger(subsystem: "io.shalala.doorman", category: "scan")
    private var watcher: FolderWatcher?

    func start() {
        watcher = FolderWatcher(folders: Scanner.folders) { [weak self] changes in self?.filesChanged(changes) }
        scan()
    }

    private func filesChanged(_ paths: [String]?) {
        if let paths { changedPaths.formUnion(paths) } else { everythingChanged = true }
        scan()
    }

    /// Runs one scan at a time. Asking during a scan runs another after it, so a busy folder can't starve it.
    func scan() {
        needsScan = true
        guard !isScanning else { return }
        isScanning = true
        Task {
            while needsScan {
                needsScan = false
                await runScan()
            }
            isScanning = false
        }
    }

    private func runScan() async {
        known = everythingChanged ? [:] : known.filter { url, _ in !changedPaths.contains { Self.affects($0, url) } }
        everythingChanged = false
        changedPaths = []

        let folders = Scanner.folders
        let result = await Task.detached { Scanner.candidates(in: folders) }.value
        let urls = Set(result.blocked).union(picked)
        let fresh = await Scanner.inspect(urls.filter { known[$0] == nil })
        known = known.filter { urls.contains($0.key) }
        for item in fresh { known[item.url] = item }
        items = known.values.filter { $0.verdict != .notBlocked && !hidden.contains(hideKey($0)) }
            .sorted { ($0.quarantine?.date ?? .distantPast, $1.name) > ($1.quarantine?.date ?? .distantPast, $0.name) }
        unreadableFolders = result.unreadableFolders
        hasScanned = true
        log.notice("Scan finished: \(self.items.count) blocked, \(self.unreadableFolders.count) unreadable folders")
    }

    /// Whether a change at `path` is the item, something inside it, or a folder above it.
    private static func affects(_ path: String, _ url: URL) -> Bool {
        let changed = path + "/", item = url.path(percentEncoded: false) + "/"
        return changed.hasPrefix(item) || item.hasPrefix(changed)
    }

    func choose(_ chosen: URL) async {
        let url = chosen.canonicalItem
        notice = nil
        let item = await Scanner.inspect([url])[0]
        guard item.verdict != .notBlocked else {
            notice = Notice(kind: .success, text: "macOS isn’t blocking “\(item.name)”. You can open it normally.")
            return
        }
        hidden.remove(hideKey(item))
        saveHidden()
        picked.insert(url)
        changedPaths.insert(item.id)
        expandedID = item.id
        scan()
    }

    func approve(_ item: Item, thenOpen: Bool) async {
        guard busyID == nil else { return }
        busyID = item.id
        notice = nil
        defer { busyID = nil }

        do {
            try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "approve “\(item.name)”")
        } catch let error as LAError where [.userCancel, .systemCancel, .appCancel].contains(error.code) {
            return
        } catch {
            notice = Notice(kind: .problem, text: "Nothing was approved. \(error.localizedDescription)")
            return
        }

        let failure = await Task.detached { () -> ApprovalError? in
            do throws(ApprovalError) { try Gatekeeper.approve(item); return nil } catch { return error }
        }.value
        changedPaths.insert(item.id)
        if let failure {
            notice = describe(failure, item)
            scan()
            return
        }
        picked.remove(item.url)
        items.removeAll { $0.id == item.id }
        notice = Notice(kind: .success, text: "Approved “\(item.name)”.")
        if thenOpen { await open(item) }
        scan()
    }

    private func open(_ item: Item) async {
        do {
            if item.isInstaller {
                _ = try await NSWorkspace.shared.open(item.url, configuration: .init())
            } else {
                _ = try await NSWorkspace.shared.openApplication(at: item.url, configuration: .init())
            }
        } catch {
            notice = Notice(kind: .problem, text: "“\(item.name)” is approved but didn’t open. \(error.localizedDescription)")
        }
    }

    func hide(_ item: Item) {
        hidden.insert(hideKey(item))
        saveHidden()
        picked.remove(item.url)
        items.removeAll { $0.id == item.id }
    }

    func moveToTrash(_ item: Item) async {
        do {
            _ = try await NSWorkspace.shared.recycle([item.url])
            picked.remove(item.url)
            notice = Notice(kind: .success, text: "Moved “\(item.name)” to the Trash.")
        } catch {
            notice = Notice(kind: .problem, text: "Couldn’t move “\(item.name)” to the Trash. \(error.localizedDescription)")
        }
        scan()
    }

    private func describe(_ error: ApprovalError, _ item: Item) -> Notice {
        switch error {
        case .changed:
            Notice(kind: .problem, text: "“\(item.name)” changed while you were looking at it, so it wasn’t approved. Check it again.")
        case .readOnlyDisk:
            Notice(kind: .problem, text: "“\(item.name)” is on a disk image. Drag it to Applications first, then approve it there.")
        case .permission:
            Notice(kind: .problem, text: "macOS didn’t let Doorman change “\(item.name)”. Turn on Doorman under App Management, then try again.",
                   settingsPane: Notice.appManagement)
        case .system(let message):
            Notice(kind: .problem, text: "Couldn’t approve “\(item.name)”. \(message).")
        }
    }

    /// Includes the download mark, so downloading the same thing again shows it again.
    private func hideKey(_ item: Item) -> String { item.id + "|" + (item.quarantine?.rest ?? "") }
    private func saveHidden() { UserDefaults.standard.set(hidden.sorted(), forKey: "hidden") }
}

/// Calls back when an app or installer arrives or changes in the watched folders.
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: ([String]?) -> Void

    /// `onChange` gets the changed paths, or nil when macOS lost track and everything may have changed.
    init(folders: [URL], onChange: @escaping ([String]?) -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info, let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] else { return }
            let flags = Array(UnsafeBufferPointer(start: flags, count: count))
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.received(paths, flags) }
        }
        let options = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
        stream = FSEventStreamCreate(nil, callback, &context, folders.map { $0.path(percentEncoded: false) } as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.5, UInt32(options))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    private func received(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        if flags.contains(where: { $0 & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 }) { return onChange(nil) }
        let relevant = zip(paths, flags).filter { path, flag in
            flag & UInt32(kFSEventStreamEventFlagItemIsDir) != 0
                || path.split(separator: "/").contains { Gatekeeper.extensions.contains(($0 as NSString).pathExtension.lowercased()) }
        }
        if !relevant.isEmpty { onChange(relevant.map(\.0)) }
    }
}
