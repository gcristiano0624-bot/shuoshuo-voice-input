# Runbook

Version: `v2.1`

## Prerequisites

- macOS with Xcode 26.5 or compatible.
- `xcodegen` installed.
- Optional: GitHub CLI authenticated for release sync.

## Generate Project

```bash
xcodegen generate
```

## Build Main App

```bash
xcodebuild -project Shuoshuo.xcodeproj \
  -scheme Shuoshuo \
  -destination 'generic/platform=iOS' \
  -configuration Debug build
```

## Build Keyboard Extension

```bash
xcodebuild -project Shuoshuo.xcodeproj \
  -scheme ShuoshuoKeyboard \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -configuration Debug build
```

## One-Command Simulator Run

```bash
./run.command
```

## Device Validation

1. Open `Shuoshuo.xcodeproj`.
2. Select a real iPhone.
3. Configure signing for main app and keyboard extension.
4. Ensure App Group `group.com.hugoguan.shuoshuo` exists for both targets.
5. Install and launch the app once.
6. Enable `说说` Keyboard in iOS Settings and turn on Full Access.
7. Open 说说 and configure ASR:
   - Doubao streaming ASR 2.0 with `X-Api-Key` or App ID + Access Token.
   - Xiaomi MiMo-V2.5-ASR with compatible base URL and API key.
8. If using cloud polish, configure `云端配置 (OpenAI 兼容)`:
   - `Base URL` can be either `.../v1` or a full `.../v1/chat/completions` endpoint.
   - `API Key` is used directly for both Quick and Pro models.
   - `快速大模型` and `高级大模型` accept manual model names such as `mimo-v2.5` and `mimo-v2.5-pro`.
9. Open Notes, Mail, WeChat, or any app with a text field.
10. Switch to 说说 Keyboard and tap the mic button.
11. Confirm iOS opens 说说 through `shuoshuo://record?autoStart=1` when standby is not active.
12. In 说说, confirm the app writes a deferred keyboard recording request immediately instead of recording in the foreground.
13. Confirm the app attempts to return before standby preparation completes.
14. If iOS still does not return to the original input field, confirm the app stays in 说说 and logs the return failure instead of jumping to the Home Screen.
15. Manually reopen the original host app and input field if needed.
16. Confirm the keyboard consumes the deferred request and starts recording after it becomes active.
17. Tap again to stop; wait for ASR/polish.
18. Return to the original text field and 说说 keyboard if iOS switched away.
19. Confirm the keyboard automatically refreshes the latest status/result and auto-inserts the polished text when eligible.

Expected behavior:

- Keyboard never records directly.
- Main app performs recording, ASR, and 说说/Typeless-style polishing.
- App Group contains the latest result and processing status.
- Keyboard displays processing errors if recording, ASR, LLM, or App Group save fails.
- Current known failure: exact automatic return to the previous host input field is still not guaranteed by iOS even after the Feishu-aligned KVC/audit/PID/process-name return work. See `docs/KNOWN_ISSUES.md`.

## Release Sync

```bash
git status --short
git add README.md CHANGELOG.md docs project.yml Sources KeyboardExtension ShuoshuoWidget tests Shuoshuo.xcodeproj
git commit -m "release: shuoshuo v2.1"
git tag -a v2.1 -m "shuoshuo v2.1"
git push origin main
git push origin v2.1
gh release create v2.1 --title "说说 v2.1" --notes-file docs/RELEASE_NOTES.md
```

## Packaging

DMG packaging is not applicable because this is an iOS app, not a macOS `.app`.

## Common Failures

### Keyboard does not appear in Settings

- Confirm `ShuoshuoKeyboard.appex` is embedded under `Shuoshuo.app/PlugIns`.
- Confirm the main app was installed after adding the extension.
- Reinstall the app.

### App Group does not share data

- Confirm both entitlements contain `group.com.hugoguan.shuoshuo`.
- Confirm Apple Developer portal includes the same App Group for both bundle IDs.
- Confirm keyboard Full Access is enabled in iOS Settings if shared UserDefaults reads fail on device.

### MiMo cloud model returns 401/404

- For cloud polish, check `云端配置 (OpenAI 兼容)` first, not the standalone MiMo ASR section.
- `Base URL` may be either a base like `https://.../v1` or a full endpoint like `https://.../v1/chat/completions`.
- Quick/Pro models now always use the cloud Base URL and API key exactly as configured.
- If 401 still persists, treat it as a provider-side credential or entitlement issue for that exact `Base URL + API key + model` combination.

### Keyboard mic button does not open the main app

- Confirm `shuoshuo` exists in the main app `CFBundleURLTypes`.
- Confirm the main app has been installed after regenerating the project.
- Open 说说 manually once, then retry from the keyboard.
- Some host apps may block `extensionContext.open` or responder-chain `openURL:` fallback from a keyboard extension.

### Microphone does not work in keyboard

Expected. iOS keyboard extensions cannot access microphone APIs. Use the main app for recording.

### Red `OSStatus 560557684` audio-session error

Observed during attempts to keep voice standby active and then start real recording.

Current mitigation:

- Voice standby no longer plays silent audio.
- Voice standby no longer activates `AVAudioSession`.
- Real recording uses `.playAndRecord` / `.measurement`, a hardware-native tap, and explicit synchronous conversion to 16kHz PCM.

If it persists:

1. Capture the shareable in-app logs around `AVAudioSession`, `AVAudioEngine`, PCM frame counts, and ASR responses.
2. Confirm no phone call, screen recording, WeChat voice call, Siri, or another recorder is active.
3. Test main-app-only recording with standby disabled.
4. Temporarily disable keyboard-triggered recording and validate `AudioRecorder.start()` in isolation.

### Typeless-like automatic return is not working

This is the main unresolved product problem. The current app can attempt `shuoshuo://record?autoStart=1`, request return immediately, prepare standby in parallel, and defer recording to the keyboard, but it still cannot reliably force iOS to return to the original host app and keep the original input session active. Treat this as an architecture/product research task, not a small bug.
