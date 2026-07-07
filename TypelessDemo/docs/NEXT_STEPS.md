# Next Steps

Version: `v1.34`

## Highest Priority

1. **Validate or redesign the host-app return flow**
   - Current state: keyboard can request main-app standby setup; main app now requests return immediately, uses saved host PID when available, and defers actual recording until the keyboard becomes active again.
   - Remaining failure: iOS may still leave the user in 说说 or fail to restore the exact original host input field even without the old `suspend` fallback.
   - Next log target: confirm whether `pid resolve runningApplications` or `pid resolve proc_pidpath` can map the saved `_hostPID` to a valid third-party bundle id on the user's device.
   - Verify whether commercial apps are using PiP, background audio, notification/Live Activity, private entitlement, or a UX workaround.
   - Decide whether the product should keep chasing exact behavior or ship a constrained fallback: open main app, record, return manually, auto-insert from keyboard.
   - Validate across WeChat, Notes, Mail, Safari, and other host apps; keep the debug logs for URL open result, app lifecycle events, standby polling, deferred recording flag, recording start/stop, and auto-insert.

2. **Repeated real-device audio validation**
   - Repeat start/stop/transcribe cycles across standby restarts, app foreground/background changes, Bluetooth routes, and audio interruptions.
   - Confirm recorded PCM duration tracks wall-clock duration and Doubao returns text after every cycle.
   - Use the seven-day shareable logs to capture any remaining route- or lifecycle-specific failures.

3. **Real device validation**
   - Confirm both bundle IDs have App Group `group.com.hugoguan.shuoshuo`.
   - Confirm 说说 keyboard is enabled with Full Access.
   - Verify `shuoshuo://record?autoStart=1` opens the main app from Notes, Mail, WeChat, and other host apps.
   - Verify the app attempts return before standby preparation completes.
   - Verify the main app writes result and status to App Group.
   - Verify the keyboard auto-refreshes and auto-inserts only after a result newer than the request timestamp exists.

4. **Prompt tuning**
   - Collect real 20-30 second Chinese natural voice samples.
   - Tune Quick and Pro prompts for Typeless-style output.
   - Check that repeated words, filler words, and mid-sentence corrections are removed.
   - Verify MiMo text models with the user's real `token-plan-sgp` endpoint and compare `mimo-v2.5` vs `mimo-v2.5-pro` output quality.

5. **Handoff UX polish**
   - Evaluate PiP and Live Activity as a separate mode, without replacing the direct return-to-host flow.
   - Extend retry beyond ASR to provider switching and App Group write failures.

## ASR Provider Work

- Continue validating Doubao WebSocket binary protocol for `bigmodel_async`, `bigmodel_nostream`, and `bigmodel`.
- Verify packet sequencing, final negative sequence packet, and partial/final text parsing against real API responses.
- Record `X-Tt-Logid`, request ID, and server error payloads for debugging.
- Validate Xiaomi MiMo `mimo-v2.5-asr` with real API Key and 20-30 second WAV input.
- Validate MiMo text-model permissions separately from MiMo ASR, because they now use different settings paths.

## Product Features

- Expand personal dictionary for names, products, acronyms, and industry terms.
- App-aware tone profiles.
- Translation mode.
- Voice edit mode for selected text.
- PiP continuous recording or keep-alive mode.

## Engineering Quality

- Add unit tests for prompt routing and cloud pipeline mode selection.
- Add mock URLSession tests for OpenAI-compatible clients.
- Add UI previews for keyboard states.
- Remove legacy `CloudPolisher` after migration confidence.
