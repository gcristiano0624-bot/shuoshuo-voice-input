# 说说 v1.19 Release Notes

Release date: 2026-06-29

## Summary

`v1.19` aligns the keyboard jump-back implementation with the researched technical plan: session-based launch, App Group handoff, whitelist-based return target resolution, and safer fallback behavior when the host app cannot be identified.

Key changes:

- **VoiceSession:** keyboard voice taps now create a session with `sessionId`, timestamp, trigger source, optional candidate host, locale, and selected text placeholder.
- **ReturnTargetResolver:** URL Scheme return is driven by `VoiceSession.candidateHost` and a whitelist mapping.
- **Safer fallback:** the app no longer blindly opens WeChat/QQ or other fallback apps when the host app is unknown.
- **Deep link sessionId:** `shuoshuo://record?autoStart=1` now carries `sessionId`.

## Installation And Usage

```bash
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic build
xcrun devicectl device install app --device <DEVICE_ID> <path-to-built-app>
```

For real microphone and keyboard extension testing, run on a physical iPhone.

## Build Verification

Build `1.19(20)` verified by regression tests and simulator build.

## Known Limitations

- iOS still does not guarantee that `extensionContext?.open()` actually brings the app to the foreground every time. The keyboard now polls and shows a fallback message if the app doesn't respond within ~5 seconds.
- If the host app cannot be identified or is not whitelisted, the app enters fallback behavior instead of opening an unrelated app.
- End-to-end latency (recording → ASR → LLM polish) is still being optimized.
