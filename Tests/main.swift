import Foundation

// Usage: tests <folder of samples made by Tests/run.sh>
let samples = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
var failures = 0
func check(_ label: String, _ passed: Bool, _ detail: Any = "") {
    print(passed ? "PASS" : "FAIL", label, passed ? "" : detail)
    if !passed { failures += 1 }
}
func sample(_ name: String) -> URL { samples.appending(path: name) }
func verdict(_ name: String) -> Verdict { Gatekeeper.inspect(sample(name)).verdict }
func approvalError(_ item: Item) -> ApprovalError? {
    do throws(ApprovalError) { try Gatekeeper.approve(item); return nil } catch { return error }
}

let unknown = Verdict.needsApproval(.unknownDeveloper(claimedName: nil, filesMismatch: false))
check("ad-hoc app needs approval", verdict("AdHoc.app") == unknown, verdict("AdHoc.app"))
check("damaged ad-hoc app needs approval, with warning",
      verdict("Broken.app") == .needsApproval(.unknownDeveloper(claimedName: nil, filesMismatch: true)), verdict("Broken.app"))
check("unsigned native app is refused", verdict("Unsigned.app") == .refused(.cannotRunUnsigned), verdict("Unsigned.app"))
check("unsigned installer needs approval", verdict("Sample.pkg") == unknown, verdict("Sample.pkg"))
check("unquarantined app is not blocked", verdict("Local.app") == .notBlocked, verdict("Local.app"))
check("line break in name is refused", { if case .refused(.unverifiable) = verdict("Line\nBreak.app") { true } else { false } }())
if FileManager.default.fileExists(atPath: sample("Notarized.app").path) {
    check("notarized app is not blocked", verdict("Notarized.app") == .notBlocked, verdict("Notarized.app"))
    check("tampered developer app is refused", { if case .refused(.tampered) = verdict("Tampered.app") { true } else { false } }(), verdict("Tampered.app"))
    let tampered = Gatekeeper.inspect(sample("Tampered.app"))
    check("approve() rejects a refused item", approvalError(tampered) == .changed)
    check("refused item stays unapproved", Quarantine.read(tampered.url)?.isApproved == false)
} else { print("SKIP notarized/tampered: no small notarized app found to copy") }

let swapped = Gatekeeper.inspect(sample("Swapped.app"))
try FileManager.default.removeItem(at: swapped.url)
try FileManager.default.copyItem(at: sample("Broken.app"), to: swapped.url)
check("item swapped after review is not approved", approvalError(swapped) == .changed)
check("swapped item stays unapproved", Quarantine.read(swapped.url)?.isApproved == false)

let app = Gatekeeper.inspect(sample("AdHoc.app")), before = app.quarantine!
check("approve succeeds", approvalError(app) == nil)
let after = Quarantine.read(app.url)!
check("approved bit set, rest of the mark kept", after.isApproved && after.rest == before.rest && after.flags == before.flags | 0x40, after)
check("nested file approved too", Quarantine.read(app.url.appending(path: "Contents/Info.plist"))?.isApproved == true)
check("file outside the bundle, reached by symlink, untouched", Quarantine.read(sample("outside.txt"))?.isApproved == false)
check("approved app no longer listed", Gatekeeper.inspect(app.url).verdict == .notBlocked)

let found = Set(Scanner.candidates(in: [samples]).blocked.map(\.lastPathComponent))
check("scan finds blocked items, also one folder down", found.isSuperset(of: ["Broken.app", "Sample.pkg", "Nested.app"]), found)
check("scan skips approved and local items", found.isDisjoint(with: ["AdHoc.app", "Local.app"]), found)
let withSlash = URL(filePath: sample("Broken.app").path + "/", directoryHint: .isDirectory)
let withoutSlash = URL(filePath: sample("Broken.app").path, directoryHint: .notDirectory)
check("an app has one identity with or without a trailing slash",
      withSlash.canonicalItem == withoutSlash.canonicalItem && withSlash.canonicalItem == Scanner.candidates(in: [samples]).blocked.first { $0.lastPathComponent == "Broken.app" })
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
