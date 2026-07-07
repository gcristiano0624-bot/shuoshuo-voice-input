# 说说 v1.34 Release Notes

Release date: 2026-07-07

## Summary

`v1.34` is an iOS source and device-debug release for the Typeless/Doubao-style keyboard handoff flow. It keeps the floating/PiP standby direction separate from the direct return-to-host direction, and adds a new PID-based return path for cases where iOS hides the host bundle identifier from the keyboard extension.

Key changes:

- **Host PID capture:** the keyboard now records private host process identifiers found in `_UIViewServiceViewControllerOperator` diagnostics.
- **PID to bundle resolution:** the main app attempts to resolve the saved host PID through `LSApplicationWorkspace.runningApplications` and `proc_pidpath` before falling back.
- **Safer host filtering:** return logic rejects self, keyboard viewservice, SpringBoard, and invalid pseudo bundle identifiers.
- **Separate standby options:** the app keeps direct return-to-host work separate from PiP/Live Activity style keep-alive work.
- **Extended diagnostics:** shared logs now include host PID capture, PID resolution, return strategy selection, and failure reasons.

## Installation And Usage

```bash
xcodegen generate
xcrun --sdk macosx swiftc tests/AudioWriterRegressionTests.swift Sources/Audio/PCM16AudioWriter.swift Sources/Audio/AudioStandbyRecoveryPolicy.swift Sources/Shared/InteractionFeedback.swift Sources/Shared/DeleteGestureStateMachine.swift Sources/Shared/KeyboardTextCommand.swift Sources/Shared/RecordingRequestTracker.swift Sources/Shared/ShuoshuoSharedStore.swift Sources/Shared/HostAppReturner.swift Sources/Shared/VoiceSession.swift Sources/Recovery/DictationRecoveryStore.swift -o /tmp/shuoshuo-regression-tests && /tmp/shuoshuo-regression-tests
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic build
xcrun devicectl device install app --device <DEVICE_ID> <path-to-built-app>
```

For real microphone and keyboard extension testing, run on a physical iPhone.

## Build Verification

Build `1.34(35)` verified by regression tests and physical-device Debug build.

Verified command:

```bash
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build
```

## Known Limitations

- iOS still does not provide a public, universal API for a third-party keyboard to identify and return to the exact host app/input field.
- The PID-based path is private-API-dependent and must be validated on every target iOS build.
- If iOS exposes neither a usable host bundle id nor a resolvable host PID, the app must remain in 说说 or ask the user to switch back manually; blindly opening a guessed app is intentionally avoided.
- End-to-end latency (recording → ASR → LLM polish) is still being optimized.

## Distribution Notes

This is an iOS project, so macOS DMG packaging is not applicable. GitHub release distribution is source/tag based; installable builds are produced locally with Xcode signing for the target device.
