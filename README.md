# Doorman

<p align="center">
  <a href="https://github.com/ShalalaX/doorman/releases/latest"><img src="docs/doorman.png" width="900" alt="Doorman open in the Mac menu bar, listing three blocked items. The first, Pixel Sketch, has Approve &amp; Open and Approve buttons."></a>
</p>

Approve the apps and installers macOS blocks, right from the menu bar. Doorman shows you who made each one and why it's blocked. If you trust it, approve it with Touch ID or your password.

**[Download the latest release](https://github.com/ShalalaX/doorman/releases/latest)** (needs macOS 27) · [doorman.shalala.io](https://doorman.shalala.io)

## Install

1. Download `Doorman.zip` from the [latest release](https://github.com/ShalalaX/doorman/releases/latest), unzip it and drag Doorman to Applications.
2. Open it. macOS says it wasn't opened. Click **Done**.
3. Go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway** next to Doorman.

You only do this the first time you open it. Then look for the door in your menu bar. If you can't see it, open Doorman again and the list appears.

### Why macOS blocks it

Doorman isn't notarized, because that takes Apple's $99-a-year developer membership. The warning means Apple hasn't checked the app, not that it found something wrong. If you'd rather not take that on trust, read the code here and [build it yourself](#build-and-test).

To check that your download is the file published here, put `Doorman.zip` and `Doorman.zip.sha256` in the same folder and run this there:

```sh
shasum -a 256 -c Doorman.zip.sha256
```

## What it won't approve

- Apps that were changed after their developer signed them.
- Apps whose signature has been revoked, often because of malware.
- Unsigned Apple silicon apps, which can't run anyway.

Doorman can't tell you an app is safe. Only approve apps from a source you trust. Once you've opened an approved app, you can't take the approval back.

## How it works

- It watches Downloads, `/Applications` and `~/Applications` for `.app` and `.pkg` files that are quarantined, not yet approved, and rejected by Gatekeeper (`spctl --assess`).
- Approving sets the user-approved bit (`0x0040`) in that item's `com.apple.quarantine` attribute. Gatekeeper stays on for everything else.
- The item is checked again right before it is approved, so one that was swapped in the meantime is not.

## Build and test

Needs Xcode 27. This makes `Doorman.app`, which macOS doesn't block because you built it:

```sh
./build.sh
```

```sh
Tests/run.sh
```

The build is signed ad hoc unless `SIGN_IDENTITY` names a certificate. The tests don't cover revoked signatures.
