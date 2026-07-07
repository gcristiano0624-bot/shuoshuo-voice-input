# Documentation Index

Current version: `v1.34`

## User And Release Docs

- `README.md` — user-facing project overview, quick start, feature summary, and current limitations.
- `CHANGELOG.md` — versioned change history.
- `docs/RELEASE_NOTES.md` — GitHub Release notes for the latest source release, `v1.34`.

## Engineering Docs

- `docs/ARCHITECTURE.md` — runtime architecture, target layout, data flow, and launch/standby architecture.
- `docs/CODE_GUIDE.md` — source map, module responsibilities, coding rules.
- `docs/FEATURE_MAP.md` — implemented features, partial features, known gaps.
- `docs/RUNBOOK.md` — build, validation, release, and troubleshooting commands.
- `docs/NEXT_STEPS.md` — current follow-up roadmap after `v1.34`.
- `docs/AI_CONTEXT.md` — compact handoff for future AI-assisted development.
- `docs/KNOWN_ISSUES.md` — current unresolved Typeless-style launch/standby issue, red error history, and next debugging plan.

## Release Snapshot

- App display name: `说说`
- App target: `Shuoshuo`
- Keyboard extension: `ShuoshuoKeyboard`
- Version: `1.34` (build `35`)
- Latest planned tag: `v1.34`
- Platform: iOS 17+
- Build tool: `xcodegen` + `xcodebuild`
- Packaging: source release; DMG not applicable for iOS.

## Current Critical Gap

The project now performs session-based jump handoff, immediate return request, deferred keyboard recording, runtime host PID capture, and PID-to-bundle return attempts. iOS still may not automatically return from the main app to the exact previous host input field; start new debugging from `docs/KNOWN_ISSUES.md`.

Cloud configuration has also changed recently: Quick/Pro model names are fully manual and always use the cloud OpenAI-compatible Base URL/API key, while MiMo ASR stays separate.
