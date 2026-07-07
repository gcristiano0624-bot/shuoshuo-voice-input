# Known Issues And Handoff

Last updated: 2026-07-07 (`v1.34`)

This document is the handoff point for the next debugging agent. It records the current product gap honestly: the project now performs session-based launch, immediate return request, and deferred keyboard recording, but iOS still does not guarantee an automatic return to the exact previous host input field.

## Primary Unresolved Issue

Target user flow:

```text
Open any host app input field
  -> switch to 说说 keyboard
  -> tap voice button
  -> 说说 opens briefly and prepares voice standby
  -> iOS returns to the original host input field
  -> keyboard auto-starts recording after it becomes active again
  -> tap voice button again to stop
  -> ASR + polish
  -> insert final text into the original input field
```

Current behavior:

- The keyboard can attempt to open the main app through `shuoshuo://record?autoStart=1`.
- The main app can enable "免跳转语音待机".
- The keyboard and main app communicate through App Group timestamps plus `VoiceSession`, including optional host PID.
- The main app now writes `keyboardDeferredRecordingRequestedAt` immediately for autoStart flows; it should not start recording while still in the foreground.
- The main app now requests return before standby preparation completes instead of waiting several seconds in the foreground.
- The keyboard can auto-insert once a finished result is available and the keyboard is active again.
- The system-level automatic return to the previous host input field is still not reliable and should be treated as the remaining unsolved piece. v1.34 adds PID-based return attempts; the next device log should confirm whether PID resolution succeeds on the target iOS build.

## Current Implementation Shape

Relevant files:

- `KeyboardExtension/KeyboardViewController.swift`
  - `openMainAppForRecording()`
  - `extensionContext?.open(url)`
  - responder-chain `openURL:` fallback
  - runtime host PID diagnostics
- `Sources/Shared/HostAppReturner.swift`
  - `bundleIdentifier(forProcessId:)`
  - `bringToFront(bundleId:)`
  - system-navigation fallback
  - `autoInsertIfNeeded()`
- `KeyboardExtension/ShuoshuoKeyboardView.swift`
  - status-driven mic UI
  - no manual insert/copy buttons in the keyboard result card
- `Sources/Views/ContentView.swift`
  - `handleDeepLink(_:)`
  - `prepareImmediateKeyboardReturnForAutoStartIfNeeded()`
  - `startVoiceStandby()`
  - `returnToHostIfNeeded()`
  - `handleStandbyRequests()`
- `Sources/Shared/ShuoshuoSharedStore.swift`
  - `standbyRequestAt`
  - `recordingRequestAt`
  - `recordingStopRequestAt`
  - `currentVoiceSession`
  - `insertedResultAt`
  - shared `phase` and `statusMessage`
- `Sources/Shared/VoiceSession.swift`
  - `VoiceSession`
  - `ReturnTargetResolver`
- `Sources/App/URLSchemeReturner.swift`
  - whitelist-based return URL resolution
  - asynchronous `UIApplication.open`
- `Sources/Audio/AudioRecorder.swift` / `PCM16AudioWriter.swift`
  - hardware-format `AVAudioEngine` tap with synchronous 16kHz mono PCM conversion and WAV writing

## Resolved In v1.01

- Recording no longer passes an `AVAudioEngine` tap buffer to a delayed main-thread task. The buffer is converted and written synchronously while its lifetime is valid.
- Recording stop and audio writes are serialized, preventing incomplete or racing finalization.
- A new standby session marks persisted request timestamps as already handled, so an old stop command cannot immediately terminate a new recording.
- Regression tests verify that one second of 48kHz input remains approximately one second after 16kHz conversion and that stale commands are ignored.

## Recent Debugging History

1. Early recording paths attempted incompatible tap formats and could crash on device.
2. `v1.01` keeps the hardware-native tap format and performs explicit synchronous conversion to the ASR format.
3. Keyboard-to-main-app handoff was added via URL Scheme.
4. URL Scheme was renamed to `typetype://record`, then migrated to `shuoshuo://record?autoStart=1`.
5. App Group status/result sharing was expanded with request timestamps.
6. A three-state keyboard button was added: standby -> recording -> stop/transcribe.
7. Haptics were added to keyboard mic taps.
8. A silent-audio standby strategy was tried to keep the main app alive in the background.
9. Silent-audio standby caused red `OSStatus 560557684` (`!int`) audio-session contention.
10. Silent-audio standby was removed. Current standby uses background task + timer polling only.
11. Keyboard result card manual "插入/复制" buttons were removed.
12. Project was migrated to "说说" bundle IDs and App Group.
13. Build 15 logs showed keyboard launch attempts reached `UIApplication`, while `extensionContext.open` returned `success=false`.
14. Build 17 changed autoStart so the main app prepares standby and defers recording until the keyboard becomes active again.
15. Build 18 (v1.18) fixed RecordingRequestTracker timing bug: `beginSession` used the same timestamp as `consumeStart`, silently dropping fresh requests. Now `startVoiceStandby` directly detects fresh requests via `isFreshRecordingRequest()`.
16. Build 18 also fixed keyboard polling: now always polls after `extensionContext?.open()` regardless of `success` value, because iOS often returns `success=true` but the app doesn't actually come to the foreground.
17. Build 18 allows re-tapping mic after 8s timeout in `.requested` phase, and corrected pbxproj file references for renamed files.
18. Build 20 (v1.19) added `VoiceSession` and `ReturnTargetResolver`; return URL schemes are now whitelist-based instead of blindly trying fallback apps.
19. Build 21 (v1.20) removed the main-thread semaphore wait around `UIApplication.open`, requests return before standby preparation completes, and removed the `suspend` fallback that forced users to the iOS Home Screen.

## Red Error: `OSStatus 560557684`

Meaning observed during debugging: audio session contention or invalid audio-session transition.

Current mitigation in code:

- `ContentView` no longer creates `AVAudioPlayer` for standby.
- `ContentView` no longer activates `AVAudioSession` for standby.
- `AudioRecorder` uses `.playAndRecord` / `.measurement`, hardware-native tap format, and explicit PCM conversion.

If the red error persists:

1. Capture live device logs.
2. Log all `AVAudioSession` category/activation calls and errors.
3. Test main-app-only recording with "免跳转语音待机" disabled.
4. Test keyboard standby request without starting recording.
5. Test recording start immediately after app foreground without backgrounding.
6. Check for external audio conflicts: phone call, WeChat call, Siri, screen recording, another recording app.

## MiMo Cloud Text Routing

Current expected behavior:

- Quick and Pro cloud models always use the `云端配置 (OpenAI 兼容)` Base URL and API key.
- The standalone Xiaomi MiMo section is only for ASR.
- Both cloud polish and MiMo ASR accept either `.../v1` or the full `.../v1/chat/completions` endpoint.

If MiMo text still returns `401` or `404` after this client-side fix, treat it as a real provider-side mismatch among the configured endpoint, API key, region, account entitlement, or model name.

## Recommended Next Debugging Plan

Instrument first, then change code.

Add temporary logs for:

- `KeyboardViewController.openMainAppForRecording`
- result of responder-chain / UIApplication runtime / modern openURL / `extensionContext?.open`
- `VoiceSession` contents before deep link handoff
- `ContentView.handleDeepLink`
- `scenePhase` transitions
- `prepareImmediateKeyboardReturnForAutoStartIfNeeded`
- `startVoiceStandby`
- `returnToHostIfNeeded`
- standby timer ticks while app is backgrounded
- `handleStandbyRequests`
- App Group timestamps before/after each tap, especially `keyboardDeferredRecordingRequestedAt`
- `AudioRecorder.start`
- `AVAudioSession.setCategory`
- `AVAudioSession.setActive`
- `AVAudioEngine` tap callbacks and `PCM16AudioWriter.write/stop`
- `KeyboardViewController.autoInsertIfNeeded`

Then test in this order:

1. Main app only: record -> stop -> ASR -> polish.
2. Keyboard opens main app through `shuoshuo://record?autoStart=1`.
3. Main app writes deferred recording request and attempts immediate return before standby preparation completes.
4. Main app standby remains active after manually returning to Notes or WeChat.
5. Keyboard tap while standby is active writes `recordingRequestAt`.
6. Keyboard consumes deferred recording request after returning to the input field.
7. Real recording starts without audio-session error.
8. Stop request is received.
9. Result is saved and auto-inserted.

## Product Decision Needed

If iOS prevents reliable Typeless-style automatic return to the previous host input field, choose one of these fallback directions:

- **Manual return flow:** keyboard opens main app, user records, user manually returns, keyboard auto-inserts.
- **PiP-style flow:** main app keeps a visible floating session where possible.
- **Foreground-only flow:** keyboard is an insertion surface only; recording always occurs in the app.
- **Research commercial behavior:** inspect Typeless/Doubao/WeChat input method UX more closely and infer whether they use private capabilities, special background modes, Live Activity guidance, or a different interaction model.

Do not present the current implementation as fully Typeless-equivalent.
