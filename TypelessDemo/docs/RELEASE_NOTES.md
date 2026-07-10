# 说说 v2.1 Release Notes

Release date: 2026-07-10

## Summary

`v2.1` is an iOS source and device-debug release focused on the Typeless/Doubao-style "open containing app, prepare standby, return to host keyboard" flow.

This release aligns the implementation with the Feishu technical document provided by the user:

- the keyboard extension still cannot record directly, so recording/ASR remains in the containing app;
- the keyboard writes session and host clues into App Group before opening `shuoshuo://record?autoStart=1`;
- the containing app prepares standby and attempts to return through explicit host candidates and URL schemes;
- no direct-return path should fall back to the iOS Home Screen when the host cannot be identified.

## Key Changes

- **Merged standby modes:** the visible "后台待机" and "返回宿主实验" choices are merged into one "免跳转待机" mode. Historical settings are normalized for compatibility.
- **KVC host probe:** the keyboard now tries runtime host fields such as `_hostBundleID` and `__hostBundleIdentifier`, matching the Feishu document's suggested direction.
- **Audit token diagnostics:** audit-token handling now attempts signing identifier and app identifier entitlement extraction, and logs permission failures explicitly.
- **PID process-name fallback:** when iOS refuses PID bundle-path resolution, the keyboard/main app can still record `proc_name` and map common host process names to a known host key.
- **Safer return behavior:** if the app cannot identify a returnable host, it stays in 说说 with logs instead of blindly suspending to the desktop.
- **Expanded tests:** regression coverage now includes KVC host identifiers, audit entitlement extraction, PID process-name mapping, and merged launch-mode settings.

## Installation And Usage

```bash
xcodegen generate
xcrun --sdk macosx swiftc tests/AudioWriterRegressionTests.swift Sources/Audio/PCM16AudioWriter.swift Sources/Audio/AudioStandbyRecoveryPolicy.swift Sources/Shared/InteractionFeedback.swift Sources/Shared/DeleteGestureStateMachine.swift Sources/Shared/KeyboardTextCommand.swift Sources/Shared/RecordingRequestTracker.swift Sources/Shared/ShuoshuoSharedStore.swift Sources/Shared/HostAppReturner.swift Sources/Shared/VoiceSession.swift Sources/Recovery/DictationRecoveryStore.swift -o /tmp/shuoshuo-regression-tests && /tmp/shuoshuo-regression-tests
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug build
xcrun devicectl device install app --device <DEVICE_ID> <path-to-built-app>
```

For real microphone, keyboard extension, App Group, and URL scheme testing, run on a physical iPhone.

## Build Verification

Build `2.1(39)` is intended to be verified by:

- local regression tests;
- generic iOS Debug build;
- physical-device Debug build and install.

## Logs To Watch

After testing the "免跳转待机" option, scan logs for:

- `keyboard host bundleId=... source=kvc`
- `keyboard audit token signingIdentifier=...`
- `keyboard audit token entitlement appIdentifier=...`
- `keyboard captured host PID=...`
- `keyboard resolved host PID=... processName=... hostKey=...`
- `returnToHost candidates ... pidName=...`
- `returnToHost attempts ...`
- `return failed mode=standbyReturn keep foreground`

These lines distinguish three different failures:

- the keyboard never saw the host;
- the host was detected but not mapped to a supported scheme;
- the supported scheme was attempted but iOS or the target app refused to foreground it.

## Known Limitations

- iOS still does not provide a public, universal API for a third-party keyboard to identify and return to the exact host app/input field.
- `_hostBundleID`, audit-token inspection, PID lookup, and process-name mapping are best-effort diagnostics and may vary across iOS versions.
- App Store-safe return still depends on known URL schemes. If the host app has no usable scheme, automatic return cannot be guaranteed.
- PiP/Live Activity/floating standby remains a separate solution path; it is not used to replace direct host return.

## Distribution Notes

This is an iOS project, so macOS DMG packaging is not applicable. GitHub release distribution is source/tag based; installable builds are produced locally with Xcode signing for the target device.
