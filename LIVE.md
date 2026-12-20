# Murmur Live 0.3.0 · macOS prototype

Build on Apple Silicon with `scripts/live-preview.sh`. Start the demo with
`open "dist/Murmur Live.app" --args --live-demo`. The app uses a separate bundle
identifier, stores new recordings in ~/Recordings/MurmurLive and starts with
auto-recording, auto-summary and the global record shortcut disabled. Avoid
running two recorders on the same live meeting.

The waveform menu opens a synthetic conversation when idle. The demo sends
sample text to the selected Codex model, without recording. During a recording
choose **Murmur Live · Подсказки…** and confirm text processing. Closing the
panel stops live suggestions but leaves recording active. Pause stops both.
The panel may be visible during screen sharing.

## Requirements

- macOS 14.2+, microphone and system-audio permissions for real meetings.
- Local whisper-cli and a multilingual model, configured in Settings.
  The live branch always uses the Whisper paths, even when the final
  transcript uses Handy. It reads mono or stereo PCM after the pause gate.
- Codex CLI signed in with access to the selected model. Sol is the default.
  Each answer uses a temporary app-server thread shared across questions in
  the same listening interval. The last ten segments and current question
  are sent as text. Audio stays local to the live pipeline. Disable Live for
  conversations that must remain entirely local.

## Checks

Run `swift test` for standard tests. The Whisper integration test uses
macOS voice Milena and skips if prerequisites are missing. Run
`MURMUR_TEST_CODEX=1 swift test --filter LivePipelineTests` for a synthetic
two-track replay using a real Codex account. No meeting files are read.

## Limits

The live transcript is a rolling view of 16 utterances. Each recognized phrase
starts a local Whisper process after 450 ms of silence or 5.4 s of continuous
speech. Overload drops older pending phrases in the preview only. All remote
speakers share a single track. Use headphones to prevent microphone echo.
The existing final transcription still runs separately after recording.
