# Code Guide

Version: `v2.1`

## Source Layout

```text
TypelessDemo/
├── project.yml
├── run.command
├── Sources/
│   ├── App/
│   ├── Audio/
│   ├── Cloud/
│   ├── Polish/
│   ├── Shared/
│   ├── Transcribe/
│   └── Views/
├── KeyboardExtension/
└── docs/
```

## Modules

### `Sources/App`

- `TypelessDemoApp.swift`: SwiftUI app entry for the Shuoshuo app target.
- `AppSettings.swift`: persisted settings, merged visible standby/return mode, and factory methods for transcriber/polisher.
- `DictationViewModel.swift`: orchestrates recording, transcription, polishing, and shared result saving.
- `LiveActivityManager.swift`: starts and updates Live Activity state for voice sessions.
- `PictureInPictureKeepAliveManager.swift`: experimental PiP keep-alive path, kept separate from direct return-to-host.
- `Shuoshuo.entitlements`: App Group capability.

### `Sources/Audio`

- `AudioRecorder.swift`: microphone permission, AVAudioSession/AVAudioEngine setup, level reporting, and recording lifecycle.
- `PCM16AudioWriter.swift`: thread-safe synchronous hardware-format to 16kHz mono PCM conversion and WAV writing.
- `InteractionFeedback.swift`: shared, testable haptic patterns and UIKit feedback playback for both app targets.

### `Sources/Transcribe`

- `Transcriber.swift`: ASR protocol and errors.
- `DoubaoStreamingASRTranscriber.swift`: Doubao streaming ASR 2.0 WebSocket binary protocol client.
- `XiaomiMiMoASRTranscriber.swift`: Xiaomi MiMo-V2.5-ASR HTTP client using base64 WAV input.
- `AppleTranscriber.swift`: legacy Apple Speech implementation, currently not exposed in simplified settings.
- `CloudASRTranscriber.swift`: legacy OpenAI-compatible cloud ASR implementation, currently not exposed in simplified settings.
- `WhisperKitTranscriber.swift`: optional WhisperKit implementation guarded by `canImport`.

### `Sources/Cloud`

- `CloudModelConfig.swift`: model enums and pipeline configuration.
- `OpenAICompatibleASRClient.swift`: legacy multipart ASR upload client.
- `OpenAICompatibleClient.swift`: chat completions client.
- `ShuoshuoCloudPipeline.swift`: Quick/Pro LLM orchestration.

### `Sources/Polish`

- `Polisher.swift`: polishing protocol and prompt templates.
- `OnDevicePolisher.swift`: local-first polishing with rule fallback.
- `CloudPolisher.swift`: legacy single-model cloud polisher retained for reference.

### `Sources/Shared`

- `HostAppReturner.swift`: best-effort return-to-host logic, including LSApplicationWorkspace diagnostics, PID-based bundle resolution, and PID process-name lookup.
- `ShuoshuoSharedStore.swift`: App Group storage boundary. Stores standby/start/stop request timestamps, deferred keyboard recording request, `VoiceSession`, host PID, processing phase/status, latest result, and auto-insert tracking.
- `VoiceSession.swift`: launch-session handoff model plus optional host PID/process-name and whitelist-based `ReturnTargetResolver`.
- `PersonalDictionary.swift`: local personal dictionary and pending correction storage.

### `Sources/Views`

- `ContentView.swift`: main UI, URL handling, immediate return request for keyboard autoStart, Feishu-aligned host-candidate assembly, voice standby polling, and keyboard-triggered recording bridge.
- `SettingsView.swift`: cloud/ASR/model settings, personal dictionary entry, and config import/export.
- `DictionaryManagerView.swift`: personal dictionary management UI.

### `KeyboardExtension`

- `KeyboardViewController.swift`: `UIInputViewController` host, URL launch attempts, KVC/audit/PID host diagnostics, start/stop request writes, haptics, and auto-insert.
- `ShuoshuoKeyboardView.swift`: SwiftUI keyboard panel and status/result card. The keyboard result card intentionally has no manual insert/copy buttons.
- `ShuoshuoKeyboard.entitlements`: App Group capability.

## Coding Rules

- Keep iOS keyboard logic lightweight; do not add audio recording or heavy model inference inside the extension.
- Keep service providers behind protocols or small clients.
- Keep prompt changes in `PolishPrompt` for easy iteration.
- Do not hard-code secrets. API keys are user supplied.
- Do not reintroduce silent-audio standby without proving it does not recreate `OSStatus 560557684`.
- Do not claim the Typeless-like automatic return flow is fully solved until it returns to the exact previous input field from at least Notes, WeChat, Feishu, and Xiaohongshu on a real device.
- For release changes, update `CHANGELOG.md`, `docs/RELEASE_NOTES.md`, `docs/AI_CONTEXT.md`, and `docs/KNOWN_ISSUES.md`.
- If jump-back behavior changes, also sync `docs/DOCUMENTATION_INDEX.md`, `docs/FEATURE_MAP.md`, `docs/NEXT_STEPS.md`, and `docs/RUNBOOK.md`.

## Versioning Policy

- Small backward-compatible fixes, diagnostics, and localized UX improvements increment the revision: `1.02` → `1.03`.
- Medium user-facing features or cross-module changes advance the minor line: `1.03` → `1.10`.
- Incompatible architecture or product changes advance the major line: `1.x` → `2.00`.
- Every product version change increments `CFBundleVersion` by one and keeps the app and keyboard extension versions identical.
- Version bumps are automatic after verified functional changes; Git tags and published releases still require explicit approval.

## Known Code Debt

- `CloudPolisher` is superseded by `ShuoshuoCloudPipeline`; it can be removed after confirming no references remain.
- Apple/OpenAI-compatible ASR classes remain in the source tree but are no longer part of the current ASR settings surface.
- `WhisperKitTranscriber` needs a real model selection UI after enabling the SPM dependency.
- The app-side standby and deferred keyboard recording flow exists; the iOS automatic return-to-host behavior remains unresolved. See `docs/KNOWN_ISSUES.md`.
