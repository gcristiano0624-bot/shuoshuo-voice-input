# Known Issues And Handoff

Last updated: 2026-07-10 (`v2.1`, build `39`)

This document is the handoff point for the next debugging pass. It records the current product gap honestly: the project can open the containing app, prepare standby, and attempt to return with Feishu-style host clues, but iOS still does not guarantee automatic return to the exact previous host input field.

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

- The keyboard attempts to open the main app through `shuoshuo://record?autoStart=1`.
- The visible settings entry is now "免跳转待机"; old "后台待机" and "返回宿主实验" values are merged into the same direct-return behavior.
- The keyboard and main app communicate through App Group timestamps plus `VoiceSession`.
- The keyboard now tries multiple host-clue paths before launch:
  - KVC runtime fields such as `_hostBundleID` and `__hostBundleIdentifier`;
  - audit token signing identifier;
  - audit token app identifier entitlements;
  - `_hostPID`;
  - PID process name.
- The main app writes `keyboardDeferredRecordingRequestedAt` immediately for autoStart flows; it should not start recording while still in the foreground.
- The main app requests return before standby preparation completes.
- If no returnable host is identified, the app keeps the user in 说说 and logs the failure instead of suspending to the Home Screen.
- The keyboard can auto-insert once a finished result is available and the keyboard is active again.

## Current Implementation Shape

Relevant files:

- `KeyboardExtension/KeyboardViewController.swift`
  - `openMainAppForRecording()`
  - `extensionContext?.open(url)`
  - responder-chain `openURL:` fallback
  - KVC host identifier probes
  - audit token diagnostics
  - runtime host PID and process-name diagnostics
- `Sources/Shared/HostAppReturner.swift`
  - `bundleIdentifier(forProcessId:)`
  - `processName(forProcessId:)`
  - `bringToFront(bundleId:)`
  - system-navigation diagnostics
- `Sources/Shared/VoiceSession.swift`
  - `VoiceSession`
  - `ReturnTargetResolver`
  - host bundle/process-name to host-key mapping
- `Sources/App/AppSettings.swift`
  - merged visible launch modes
- `Sources/Views/ContentView.swift`
  - `handleDeepLink(_:)`
  - `prepareImmediateKeyboardReturnForAutoStartIfNeeded()`
  - `startVoiceStandby()`
  - `returnToHostIfNeeded()`
  - `handleStandbyRequests()`
- `Sources/App/URLSchemeReturner.swift`
  - whitelist-based return URL resolution
  - asynchronous `UIApplication.open`
- `Sources/Shared/ShuoshuoSharedStore.swift`
  - `standbyRequestAt`
  - `recordingRequestAt`
  - `recordingStopRequestAt`
  - `currentVoiceSession`
  - `insertedResultAt`
  - shared `phase` and `statusMessage`
- `KeyboardExtension/ShuoshuoKeyboardView.swift`
  - status-driven mic UI
  - no manual insert/copy buttons in the keyboard result card
- `Sources/Audio/AudioRecorder.swift` / `PCM16AudioWriter.swift`
  - hardware-format `AVAudioEngine` tap with synchronous 16kHz mono PCM conversion and WAV writing

## Recent Debugging History

1. Early recording paths attempted incompatible tap formats and could crash on device.
2. `v1.01` kept the hardware-native tap format and performed explicit synchronous conversion to the ASR format.
3. Keyboard-to-main-app handoff was added via URL Scheme.
4. URL Scheme was renamed to `typetype://record`, then migrated to `shuoshuo://record?autoStart=1`.
5. App Group status/result sharing was expanded with request timestamps.
6. A three-state keyboard button was added: standby -> recording -> stop/transcribe.
7. Silent-audio standby was tried to keep the main app alive in the background.
8. Silent-audio standby caused red `OSStatus 560557684` (`!int`) audio-session contention.
9. Silent-audio standby was removed. Current standby uses background task + timer polling only.
10. Build 18 fixed `RecordingRequestTracker` timing and keyboard polling after `extensionContext?.open()`.
11. Build 20 (`v1.19`) added `VoiceSession` and `ReturnTargetResolver`; return URL schemes became whitelist-based.
12. Build 21 (`v1.20`) removed the direct-return `suspend` fallback that forced users to the Home Screen.
13. Build 35 (`v1.34`) added host PID capture and PID-to-bundle attempts.
14. Build 39 (`v2.1`) adds Feishu-aligned KVC host-id probes, audit entitlement diagnostics, PID process-name mapping, and merged standby/return settings.

## Next Device Log Checklist

When testing "免跳转待机", capture the logs and check in this order:

1. Did the keyboard log a KVC host bundle id?
   - Look for `keyboard host bundleId=... source=kvc`.
2. Did audit token extraction return anything useful?
   - Look for `keyboard audit token signingIdentifier=...`.
   - Look for `keyboard audit token entitlement appIdentifier=...`.
3. Did PID capture work?
   - Look for `keyboard captured host PID=...`.
4. Did PID process-name fallback work?
   - Look for `keyboard resolved host PID=... processName=... hostKey=...`.
5. Did the main app receive return candidates?
   - Look for `returnToHost candidates ... pidName=...`.
6. Did the URL scheme returner attempt the expected host?
   - Look for `returnToHost attempts ...`.
7. If return failed, did it stay in 说说 instead of going Home Screen?
   - Look for `return failed mode=standbyReturn keep foreground`.

## Red Error: `OSStatus 560557684`

Meaning observed during debugging: audio session contention or invalid audio-session transition.

Current mitigation in code:

- `ContentView` no longer creates `AVAudioPlayer` for standby.
- `ContentView` no longer activates `AVAudioSession` for standby.
- `AudioRecorder` uses `.playAndRecord` / `.measurement`, hardware-native tap format, and explicit PCM conversion.

If the red error persists:

1. Capture live device logs.
2. Log all `AVAudioSession` category/activation calls and errors.
3. Test main-app-only recording with "免跳转待机" disabled.
4. Test keyboard standby request without starting recording.
5. Test recording start immediately after app foreground without backgrounding.
6. Check for external audio conflicts: phone call, WeChat call, Siri, screen recording, another recording app.

## MiMo Cloud Text Routing

Current expected behavior:

- Quick and Pro cloud models always use the `云端配置 (OpenAI 兼容)` Base URL and API key.
- The standalone Xiaomi MiMo section is only for ASR.
- Both cloud polish and MiMo ASR accept either `.../v1` or the full `.../v1/chat/completions` endpoint.

If MiMo text still returns `401` or `404` after this client-side fix, treat it as a real provider-side mismatch among the configured endpoint, API key, region, account entitlement, or model name.

## Product Decision Boundary

Do not present the current implementation as fully Typeless-equivalent until device logs prove that:

- the keyboard can identify the host;
- the identified host maps to a usable scheme;
- iOS accepts the scheme open request;
- the original input field restores the keyboard and consumes the deferred recording request.

PiP/Live Activity/floating standby remains a separate solution path. It is not a substitute for the direct return-to-host flow requested by the user.
