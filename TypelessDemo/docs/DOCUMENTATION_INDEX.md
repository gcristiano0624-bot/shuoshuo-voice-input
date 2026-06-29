# Documentation Index

Current version: `v1.17`

## User And Release Docs

- `README.md` — user-facing project overview, quick start, feature summary, and current limitations.
- `CHANGELOG.md` — versioned change history.
- `docs/RELEASE_NOTES.md` — GitHub Release notes for the latest source release, `v1.17`.

## Engineering Docs

- `docs/ARCHITECTURE.md` — runtime architecture, target layout, data flow, and launch/standby architecture.
- `docs/CODE_GUIDE.md` — source map, module responsibilities, coding rules.
- `docs/FEATURE_MAP.md` — implemented features, partial features, known gaps.
- `docs/RUNBOOK.md` — build, validation, release, and troubleshooting commands.
- `docs/NEXT_STEPS.md` — roadmap after `v1.02`.
- `docs/AI_CONTEXT.md` — compact handoff for future AI-assisted development.
- `docs/KNOWN_ISSUES.md` — current unresolved Typeless-style launch/standby issue, red error history, and next debugging plan.

## Release Snapshot

- App display name: `说说`
- App target: `Shuoshuo`
- Keyboard extension: `ShuoshuoKeyboard`
- Version: `1.17` (build `18`)
- Latest planned tag: `v1.17`
- Platform: iOS 17+
- Build tool: `xcodegen` + `xcodebuild`
- Packaging: source release; DMG not applicable for iOS.

## Current Critical Gap

The project now prepares voice standby through the main app and defers recording until the keyboard becomes active again. iOS still may not automatically return from the main app to the exact previous host input field; start new debugging from `docs/KNOWN_ISSUES.md`.

Cloud configuration has also changed recently: Quick/Pro model names are fully manual and always use the cloud OpenAI-compatible Base URL/API key, while MiMo ASR stays separate.
