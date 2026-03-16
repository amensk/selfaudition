# SelfAudition (iPhone)

SelfAudition is a SwiftUI iOS app for self-tape rehearsals:
- Import dialogue scripts from `.csv` or plain text.
- Choose **your character**.
- Choose which **character(s) the app performs**.
- Set a **start line** and **end line** for focused runs.
- The app listens for your spoken cue and auto-plays partner lines with selected voices.

## Script Formats

## 1) Preferred CSV format
Header must be:

`character,text,cue,pre_delay_ms,post_delay_ms`

Minimal CSV also works:

`character,text`

Example file: [SelfAudition/Resources/SampleScript.csv](./SelfAudition/Resources/SampleScript.csv)

## 2) Plain text fallback
Supported patterns:
- `CHARACTER: line`
- Screenplay style:
  - `CHARACTER`
  - `dialogue line`

## Build & Run
1. Generate Xcode project:
```bash
cd SelfAudition
xcodegen generate
```
2. Open `SelfAudition.xcodeproj` in Xcode.
3. Select an iPhone simulator or device and run.
4. Accept microphone + speech recognition permissions.

## AI Prompt for Conversion
A ready prompt is in [SelfAudition/Resources/ScriptTransformPrompt.md](./SelfAudition/Resources/ScriptTransformPrompt.md).

## Notes
- Speech match quality depends on pronunciation/noise; tune `Match Threshold` in-app.
- `cue=manual` means you can move forward using **Skip Current Line**.
- `pre_delay_ms` and `post_delay_ms` let you fine-tune pacing.
