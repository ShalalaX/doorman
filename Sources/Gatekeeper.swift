import Foundation
import Security

/// The `com.apple.quarantine` mark macOS puts on downloads: `flags;hex time;app that downloaded it;id`.
nonisolated struct Quarantine: Equatable, Sendable {
    static let attribute = "com.apple.quarantine"
    /// Set by macOS when someone approves an item ("Open Anyway" in System Settings).
    static let approvedBit = 0x0040

    let flags: Int
    let rest: String

    var isApproved: Bool { flags & Self.approvedBit != 0 }
    var approvedValue: String { String(format: "%04x", flags | Self.approvedBit) + ";" + rest }

    private var fields: [Substring] { rest.split(separator: ";", omittingEmptySubsequences: false) }
    var date: Date? {
        guard let hex = fields.first, let seconds = Int(hex, radix: 16), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }
    var agent: String? {
        guard fields.count > 1, !fields[1].isEmpty else { return nil }
        return String(fields[1])
    }

    init?(raw: String) {
        guard let separator = raw.firstIndex(of: ";"), let flags = Int(raw[..<separator], radix: 16) else { return nil }
        self.flags = flags
        rest = String(raw[raw.index(after: separator)...])
    }

    static func read(_ url: URL) -> Quarantine? {
        guard let data = ExtendedAttribute.read(attribute, at: url) else { return nil }
        return Quarantine(raw: String(decoding: data, as: UTF8.self))
    }
}

nonisolated extension URL {
    /// One spelling per item. Folders, and so apps, otherwise come with or without a trailing slash.
    var canonicalItem: URL {
        var path = standardizedFileURL.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return URL(filePath: path, directoryHint: .notDirectory)
    }
}

nonisolated enum ExtendedAttribute {
    static func read(_ name: String, at url: URL) -> Data? {
        let path = url.path(percentEncoded: false)
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
        return count > 0 ? data.prefix(count) : nil
    }

    /// Replaces an attribute that is already there. Returns 0 or an errno.
    static func replace(_ name: String, with value: String, at url: URL) -> Int32 {
        let bytes = Array(value.utf8)
        let result = setxattr(url.path(percentEncoded: false), name, bytes, bytes.count, 0, XATTR_NOFOLLOW | XATTR_REPLACE)
        return result == 0 ? 0 : errno
    }
}

/// Why macOS blocks an item that the user may still choose to approve.
nonisolated enum Reason: Equatable, Sendable {
    case unknownDeveloper(claimedName: String?, filesMismatch: Bool)
    case notNotarized(developer: String)
}

/// Why Doorman will not approve an item.
nonisolated enum Refusal: Equatable, Sendable {
    case tampered(developer: String)
    case revoked
    case cannotRunUnsigned
    case unverifiable(String)
}

nonisolated enum Verdict: Equatable, Sendable {
    case notBlocked
    case needsApproval(Reason)
    case refused(Refusal)
}

nonisolated struct Item: Identifiable, Equatable, Sendable {
    let url: URL
    let verdict: Verdict
    let quarantine: Quarantine?
    let source: String?
    /// Changes if the item is swapped or re-signed between showing it and approving it.
    let fingerprint: String

    var id: String { url.path(percentEncoded: false) }
    var isInstaller: Bool { Gatekeeper.isInstaller(url) }
    /// File name without invisible characters, which can be used to disguise a name.
    var name: String {
        let visible = url.lastPathComponent.unicodeScalars.filter {
            ![.format, .control].contains($0.properties.generalCategory)
        }
        return String(String.UnicodeScalarView(visible))
    }
    var canApprove: Bool { if case .needsApproval = verdict { true } else { false } }
}

nonisolated enum ApprovalError: Error, Equatable {
    case changed
    case readOnlyDisk
    case permission
    case system(String)
}

nonisolated enum Gatekeeper {
    static let extensions: Set<String> = ["app", "pkg", "mpkg"]
    static func isInstaller(_ url: URL) -> Bool { ["pkg", "mpkg"].contains(url.pathExtension.lowercased()) }

    // MARK: Inspecting

    static func inspect(_ url: URL) -> Item {
        let quarantine = Quarantine.read(url)
        let verdict: Verdict
        if quarantine == nil || quarantine!.isApproved {
            verdict = .notBlocked
        } else if url.path(percentEncoded: false).contains(where: \.isNewline) {
            // The tools below print the path, so a line break in it could fake their output.
            verdict = .refused(.unverifiable("Its name contains a line break."))
        } else {
            let assessment = run("/usr/sbin/spctl", ["--assess", "-vv", "--type", isInstaller(url) ? "install" : "execute", url.path(percentEncoded: false)])
            if assessment.status == 0 {
                verdict = .notBlocked
            } else if saysRevoked(assessment.output, excluding: url) {
                verdict = .refused(.revoked)
            } else {
                verdict = isInstaller(url) ? installerVerdict(url) : appVerdict(url)
            }
        }
        return Item(url: url, verdict: verdict, quarantine: quarantine, source: downloadHost(url), fingerprint: fingerprint(url))
    }

    private static func saysRevoked(_ output: String, excluding url: URL) -> Bool {
        let text = output.replacingOccurrences(of: url.path(percentEncoded: false), with: "").lowercased()
        return ["revoked", "deny list", "explicit deny", "malware"].contains { text.contains($0) }
    }

    private static func appVerdict(_ url: URL) -> Verdict {
        var created: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &created)
        guard createStatus == errSecSuccess, let code = created else {
            return .refused(.unverifiable(message(createStatus)))
        }

        let full = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let revocation = SecCSFlags(rawValue: full.rawValue | UInt32(1 << 30)) // kSecCSEnforceRevocationChecks
        var status = SecStaticCodeCheckValidity(code, revocation, nil)
        if isRevoked(status) { return .refused(.revoked) }
        // The revocation check needs the network, so judge everything else without it.
        if status != errSecSuccess { status = SecStaticCodeCheckValidity(code, full, nil) }
        if isRevoked(status) { return .refused(.revoked) }

        if status == errSecCSUnsigned {
            return needsSignatureToRun(url) ? .refused(.cannotRunUnsigned)
                : .needsApproval(.unknownDeveloper(claimedName: nil, filesMismatch: false))
        }

        let developer = signer(of: code)
        let mismatches: Set<OSStatus> = [errSecCSSignatureFailed, errSecCSBadResource, errSecCSResourcesInvalid,
                                         errSecCSResourcesNotFound, errSecCSResourcesNotSealed, errSecCSBadNestedCode]
        if mismatches.contains(status) {
            if let developer { return .refused(.tampered(developer: developer)) }
            return .needsApproval(.unknownDeveloper(claimedName: nil, filesMismatch: true))
        }
        guard status == errSecSuccess || status == errSecCSUnsignedNestedCode else {
            return .refused(.unverifiable(message(status)))
        }
        guard let developer else { return .needsApproval(.unknownDeveloper(claimedName: nil, filesMismatch: false)) }
        // Anyone can put any name in a home-made certificate. Only believe ones Apple issued.
        return isAppleIssued(code) ? .needsApproval(.notNotarized(developer: developer))
            : .needsApproval(.unknownDeveloper(claimedName: developer, filesMismatch: false))
    }

    private static func installerVerdict(_ url: URL) -> Verdict {
        let lines = run("/usr/sbin/pkgutil", ["--check-signature", url.path(percentEncoded: false)]).output
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let status = lines.first(where: { $0.hasPrefix("Status: ") })?.dropFirst(8).lowercased() else {
            return .refused(.unverifiable("macOS couldn't read this installer."))
        }
        let developer = lines.first { $0.hasPrefix("1. ") }.map { displayName(String($0.dropFirst(3))) }
        if status.contains("no signature") { return .needsApproval(.unknownDeveloper(claimedName: nil, filesMismatch: false)) }
        if status.contains("revoked") { return .refused(.revoked) }
        if status.contains("invalid") { return .refused(.tampered(developer: developer ?? "its developer")) }
        if status.contains("issued by apple"), let developer { return .needsApproval(.notNotarized(developer: developer)) }
        return .needsApproval(.unknownDeveloper(claimedName: developer, filesMismatch: false))
    }

    private static func isRevoked(_ status: OSStatus) -> Bool {
        status == errSecCSRevokedNotarization || status == errSecCertificateRevoked || status == -2_147_409_652 // CSSMERR_TP_CERT_REVOKED
    }

    private static func signer(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let certificates = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first, let summary = SecCertificateCopySubjectSummary(leaf) as String? else { return nil }
        return displayName(summary)
    }

    private static func isAppleIssued(_ code: SecStaticCode) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess
    }

    /// "Developer ID Application: Jane Doe (ABC123)" -> "Jane Doe (ABC123)"
    private static func displayName(_ certificateName: String) -> String {
        guard let colon = certificateName.range(of: ": ") else { return certificateName }
        return String(certificateName[colon.upperBound...])
    }

    /// Apple silicon refuses to run native code that has no signature at all.
    private static func needsSignatureToRun(_ url: URL) -> Bool {
        #if arch(arm64)
        return Bundle(url: url)?.executableArchitectures?.contains(NSNumber(value: NSBundleExecutableArchitectureARM64)) ?? false
        #else
        return false
        #endif
    }

    private static func message(_ status: OSStatus) -> String {
        SecCopyErrorMessageString(status, nil) as String? ?? "Error \(status)."
    }

    private static func downloadHost(_ url: URL) -> String? {
        guard let data = ExtendedAttribute.read("com.apple.metadata:kMDItemWhereFroms", at: url),
              let links = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return nil }
        // The page it was linked from says more than the file host, which is often a CDN.
        return links.reversed().lazy.compactMap { URL(string: $0)?.host() }.first
    }

    private static func fingerprint(_ url: URL) -> String {
        var info = stat()
        lstat(url.path(percentEncoded: false), &info)
        var parts = ["\(info.st_dev)", "\(info.st_ino)"]
        if isInstaller(url) {
            parts += ["\(info.st_size)", "\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"]
        } else {
            var code: SecStaticCode?, details: CFDictionary?
            if SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
               SecCodeCopySigningInformation(code, [], &details) == errSecSuccess,
               let hash = (details as? [String: Any])?[kSecCodeInfoUnique as String] as? Data {
                parts.append(hash.map { String(format: "%02x", $0) }.joined())
            }
        }
        return parts.joined(separator: "-")
    }

    private static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: Approving

    /// Marks this one item as approved, the way System Settings does. Gatekeeper stays on for everything else.
    static func approve(_ item: Item) throws(ApprovalError) {
        let current = inspect(item.url)
        guard item.canApprove, current.verdict == item.verdict, current.fingerprint == item.fingerprint else { throw .changed }

        var nested: [URL] = []
        if let files = FileManager.default.enumerator(at: item.url, includingPropertiesForKeys: [.isSymbolicLinkKey]) {
            for case let file as URL in files where (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true {
                nested.append(file)
            }
        }
        // The item itself goes last, so a failure part-way leaves it blocked.
        for file in nested + [item.url] {
            guard let mark = Quarantine.read(file), !mark.isApproved else { continue }
            let code = ExtendedAttribute.replace(Quarantine.attribute, with: mark.approvedValue, at: file)
            switch code {
            case 0: continue
            case EROFS: throw .readOnlyDisk
            // Locked files inside a bundle keep their mark. macOS decides by the bundle's own.
            case EACCES where file != item.url: continue
            case EPERM, EACCES: throw .permission
            default: throw .system(String(cString: strerror(code)))
            }
        }
    }
}

nonisolated enum Scanner {
    struct Result: Sendable {
        var blocked: [URL] = []
        var unreadableFolders: [URL] = []
    }

    static var folders: [URL] {
        [.downloadsDirectory, URL(filePath: "/Applications", directoryHint: .isDirectory),
         .homeDirectory.appending(path: "Applications", directoryHint: .isDirectory)]
    }

    /// Apps and installers still marked as unapproved downloads, up to one folder deep.
    static func candidates(in folders: [URL]) -> Result {
        var result = Result()
        for folder in folders where FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
            do { try collect(folder, depth: 0, into: &result.blocked) } catch { result.unreadableFolders.append(folder) }
        }
        return result
    }

    private static func collect(_ folder: URL, depth: Int, into found: inout [URL]) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) {
            guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true else { continue }
            if Gatekeeper.extensions.contains(url.pathExtension.lowercased()) {
                if let mark = Quarantine.read(url), !mark.isApproved { found.append(url.canonicalItem) }
            } else if depth == 0, values.isDirectory == true, values.isPackage != true {
                try? collect(url, depth: 1, into: &found)
            }
        }
    }

    static func inspect(_ urls: [URL]) async -> [Item] {
        await withTaskGroup(of: Item.self) { group in
            var remaining = urls.makeIterator(), items: [Item] = []
            for _ in 0..<4 { if let url = remaining.next() { group.addTask { Gatekeeper.inspect(url) } } }
            while let item = await group.next() {
                items.append(item)
                if let url = remaining.next() { group.addTask { Gatekeeper.inspect(url) } }
            }
            return items
        }
    }
}
