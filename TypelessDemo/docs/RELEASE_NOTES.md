# 说说 v1.20 Release Notes

Release date: 2026-06-29

## Summary

`v1.20` fixes the second-stage jump-back behavior: the app no longer waits for standby preparation before returning, URL scheme return no longer blocks the main thread, and failed return no longer minimizes 说说 to the iOS Home Screen.

Key changes:

- **Immediate return:** autoStart deep links now write the deferred recording flag and request return before standby preparation finishes.
- **Async URL return:** `UIApplication.open` is no longer wrapped in a main-thread semaphore wait.
- **No desktop fallback:** failed return no longer calls `suspend`, because that only returns to the iOS Home Screen.
- **Resolver reuse:** return still uses `VoiceSession` and known bundle-id mappings before LSApplicationWorkspace fallback.

## Installation And Usage

```bash
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic build
xcrun devicectl device install app --device <DEVICE_ID> <path-to-built-app>
```

For real microphone and keyboard extension testing, run on a physical iPhone.

## Build Verification

Build `1.20(21)` verified by regression tests and simulator build.

## Known Limitations

- iOS still does not guarantee that `extensionContext?.open()` actually brings the app to the foreground every time. The keyboard now polls and shows a fallback message if the app doesn't respond within ~5 seconds.
- If the host app cannot be identified or is not whitelisted, the app enters fallback behavior instead of opening an unrelated app.
- End-to-end latency (recording → ASR → LLM polish) is still being optimized.
