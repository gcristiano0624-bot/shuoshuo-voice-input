# 说说 v1.18 Release Notes

Release date: 2026-06-24

## Summary

`v1.18` fixes the keyboard-to-app auto-open and auto-record flow. When the user taps the microphone button on the keyboard while "免跳转语音待机" is not active, the app now reliably opens, enables standby, starts recording, and suspends back to the keyboard.

Key fixes:

- **RecordingRequestTracker timing bug:** The tracker's `beginSession()` was initialized with the same timestamp that `consumeStart()` later compared, causing `timestamp > handledStart` to be `false`. Now `startVoiceStandby()` directly detects fresh recording requests via `isFreshRecordingRequest()`.
- **`extensionContext?.open()` unreliable success:** iOS often returns `success=true` but the app doesn't actually come to the foreground. The keyboard now always starts polling after the open attempt, regardless of the callback value.
- **`.requested` phase blocking:** Previously, once the status was `.requested`, tapping the mic again was permanently blocked. Now it allows retry after 8 seconds.
- **Project file references:** Three renamed files (`ShuoshuoKeyboardView`, `ShuoshuoSharedStore`, `ShuoshuoCloudPipeline`) now have correct references in `project.pbxproj`.
- **Missing entitlements files:** `TypelessDemo.entitlements` and `TypelessKeyboard.entitlements` were created.

## Installation And Usage

```bash
xcodebuild -project TypelessDemo.xcodeproj -scheme TypelessDemo -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic build
xcrun devicectl device install app --device <DEVICE_ID> <path-to-built-app>
```

For real microphone and keyboard extension testing, run on a physical iPhone.

## Build Verification

Build `1.18(19)` verified on `HUGO's iPhone Pro Max`.

## Known Limitations

- iOS still does not guarantee that `extensionContext?.open()` actually brings the app to the foreground every time. The keyboard now polls and shows a fallback message if the app doesn't respond within ~5 seconds.
- If the app fails to open automatically, the user can manually open "说说" — the persistent autoStart flag (10s window) will trigger recording when the app becomes active.
- End-to-end latency (recording → ASR → LLM polish) is still being optimized.
