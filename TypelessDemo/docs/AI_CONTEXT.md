# AI Context

Version: `v1.34` (build `35`)

## Project Intent

Build an iOS AI voice input prototype now branded as "说说", inspired by Typeless/Doubao input method behavior. The product value is not raw speech transcription; it is turning long-form natural speech into concise, structured, ready-to-send text.

## Current State

- Main app records through an `AVAudioEngine` hardware-format tap. `PCM16AudioWriter` synchronously converts each callback buffer to 16kHz mono Int16 and writes WAV without allowing the temporary tap buffer to escape its callback.
- ASR settings currently expose only Doubao streaming ASR 2.0 and Xiaomi MiMo-V2.5-ASR.
- Quick/Pro cloud polish models are now fully manual and always use the cloud OpenAI-compatible `Base URL + API key`.
- OpenAI-compatible requests now accept either `.../v1` or a full `.../v1/chat/completions` endpoint.
- Keyboard extension displays shared status/result and auto-inserts the latest polished result when it becomes active and the result is newer than the request timestamp.
- Keyboard mic button writes App Group request timestamps and attempts `shuoshuo://record?autoStart=1` when standby is not active.
- Keyboard launch attempts now try responder-chain `openURL:`, `UIApplication.openURL` runtime, modern `openURL:options:completionHandler:`, and `extensionContext.open`, with debug logs for each path.
- Main app autoStart no longer starts recording in the foreground. It writes `keyboardDeferredRecordingRequestedAt`, requests return immediately when launched from the keyboard, and the keyboard consumes that flag when it becomes active again and then starts recording.
- Main app has a "免跳转语音待机" mode, currently implemented as background task + timer polling. Silent-audio keep-alive was removed because it caused audio-session contention.
- v1.0 keyboard UX: delete key now has medium/heavy haptics; the bottom keyboard-switch row was removed and a small globe moved to the header; keyboard height reduced (~286 → 220 min); recording mic button shows a live 7-bar waveform plus a red glow driven by real-time RMS audio level shared via App Group (`shared.audioLevel`); main mic button uses heavy 1.0 haptics.
- v1.0 app behavior: entering the app no longer auto-started voice standby/mic; a persisted standby toggle was reset on cold launch unless standby was already running. The current deeplink is `shuoshuo://record?autoStart=1`.
- `RecordingRequestTracker` scopes keyboard start/stop timestamps to the active standby session, preventing stale commands from being replayed after relaunch.
- Local usage statistics and seven-day rolling/shareable debug logs are available in the main app.
- Voice start/stop, delete/repeat-delete, and clear gestures use shared strong haptic patterns from `InteractionFeedback.swift`.
- Keyboard and main app recording controls share a prominent red `REC` language with timer, live waveform, pulse and stop affordance.
- Settings now support JSON config import/export for ASR/LLM/Base URL/API Key/Doubao/MiMo settings.
- Personal dictionary UI and shared storage are present.
- Version is set to `1.34` (build `35`); `v1.34` is the intended next tag.
- This is an iOS source release; DMG packaging is not applicable.
- v1.18 fixed the keyboard auto-open flow: `RecordingRequestTracker` timing bug (silent request drop), keyboard always polling after `extensionContext?.open()`, and `.requested` phase timeout allowing retry.
- The requested flow is now: keyboard mic tap -> app opens -> immediate return request -> standby continues preparing in app -> keyboard auto-starts recording after it becomes active again. Remaining unreliability is that iOS still does not guarantee a return to the exact previous host input field.
- v1.19 adds `VoiceSession` and `ReturnTargetResolver`; URL Scheme return is whitelist-based and no longer blindly opens fallback apps when the host is unknown.
- v1.20 changes autoStart deep-link handling to request keyboard return before standby preparation completes, makes URL scheme return asynchronous, and removes the `suspend` fallback that sent users to the iOS Home Screen.
- v1.34 adds runtime host PID capture and PID-to-bundle return attempts, while keeping PiP/Live Activity keep-alive work separate from direct return-to-host behavior.

## Important Constraints

- iOS Keyboard Extension cannot access microphone.
- Keyboard Extension should stay lightweight.
- System English/Pinyin keyboard UI cannot be embedded directly.
- App Group is required for main app / keyboard extension data exchange.
- iOS does not provide a general public API for a third-party keyboard to open its containing app and then force-return to the original host app/input field. Logs from build 15 showed `extensionContext.open completed success=false`; runtime `UIApplication` paths can be invoked but still do not guarantee system navigation.
- Background polling from the main app may be suspended by iOS. Previous background audio keep-alive reduced suspension risk but introduced `OSStatus 560557684` contention.
- MiMo cloud text errors should now be treated as true provider-side compatibility or entitlement problems for the configured `Base URL + API key + model`, not as a client-side auto-routing issue.

## Key Files

- `project.yml`
- `Sources/App/DictationViewModel.swift`
- `Sources/App/AppSettings.swift`
- `Sources/Audio/AudioRecorder.swift`
- `Sources/Audio/PCM16AudioWriter.swift`
- `Sources/Shared/RecordingRequestTracker.swift`
- `Sources/Shared/InteractionFeedback.swift`
- `Sources/Views/RecordingControlBar.swift`
- `Sources/Cloud/OpenAICompatibleClient.swift`
- `Sources/Cloud/ShuoshuoCloudPipeline.swift`
- `Sources/Shared/ShuoshuoSharedStore.swift`
- `Sources/Shared/PersonalDictionary.swift`
- `Sources/Transcribe/DoubaoStreamingASRTranscriber.swift`
- `Sources/Transcribe/XiaomiMiMoASRTranscriber.swift`
- `Sources/Views/ContentView.swift`
- `KeyboardExtension/ShuoshuoKeyboardView.swift`
- `KeyboardExtension/KeyboardViewController.swift`

## Verification Snapshot

Latest verified commands:

```bash
xcrun --sdk macosx swiftc tests/AudioWriterRegressionTests.swift Sources/Audio/PCM16AudioWriter.swift Sources/Audio/AudioStandbyRecoveryPolicy.swift Sources/Shared/InteractionFeedback.swift Sources/Shared/DeleteGestureStateMachine.swift Sources/Shared/KeyboardTextCommand.swift Sources/Shared/RecordingRequestTracker.swift Sources/Shared/ShuoshuoSharedStore.swift Sources/Shared/HostAppReturner.swift Sources/Shared/VoiceSession.swift Sources/Recovery/DictationRecoveryStore.swift -o /tmp/shuoshuo-regression-tests && /tmp/shuoshuo-regression-tests
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'generic/platform=iOS Simulator' build -quiet
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -destination 'id=00008130-001028810A10001C' -configuration Debug build -quiet
xcodebuild -project Shuoshuo.xcodeproj -scheme Shuoshuo -configuration Debug -destination 'id=C435F99D-3A2D-5916-9325-3365E6B875E5' -derivedDataPath build/DerivedData build
```

## Unresolved Problem

The current implementation still fails the user's target behavior:

```text
host input field -> 说说 keyboard mic -> open 说说 -> prepare standby -> return to host input field -> keyboard auto-starts recording -> tap mic to stop -> ASR/polish -> insert
```

Do not assume remaining issues are simple UI bugs. The app-side standby and keyboard deferred start are implemented; remaining failures are likely iOS lifecycle/navigation constraints or host-app-specific behavior.

## Next Best Task

Read `docs/KNOWN_ISSUES.md`, then validate build `1.34(35)` on device:

- keyboard mic tap branch
- `extensionContext.open` success/failure
- responder-chain / UIApplication runtime / modern openURL fallback
- main app `onOpenURL`
- app lifecycle foreground/background
- standby polling timer firing
- App Group timestamps
- `AVAudioSession` category/activation
- `keyboardDeferredRecordingRequestedAt`
- keyboard `startDeferredRecordingIfNeeded`
- host PID capture and `pid resolve ...` logs
- `AVAudioEngine` tap delivery and `PCM16AudioWriter.write/stop`
- keyboard `autoInsertIfNeeded`
