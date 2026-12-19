# Doorman

A macOS 27 menu bar app that lists the apps and installers macOS is blocking, and lets you approve them one at a time with Touch ID or your password.

Download: https://doorman.shalala.io

## How it works

- It watches Downloads, /Applications and ~/Applications for `.app` and `.pkg` files that are quarantined, not yet approved, and rejected by Gatekeeper (`spctl --assess`).
- Approving sets the user-approved bit (`0x0040`) in that item's `com.apple.quarantine` attribute. Gatekeeper stays on for everything else.
- The item is checked again right before it is approved, so one that was swapped in the meantime is not.
- It won't approve items that were changed after a developer signed them, items with a revoked signature, or unsigned Apple silicon apps, which can't run anyway.

An approval can't be taken back: macOS ignores the change once the app has been opened.

## Build and test

Needs Xcode 27.

```bash
./build.sh
```

```bash
Tests/run.sh
```

The build is signed ad hoc unless `SIGN_IDENTITY` names a certificate. The tests don't cover revoked signatures.
