# Validation record

## Local checks completed

- Xcode 27.2: generic iOS Simulator build succeeded (arm64 and x86_64).
- iPhone 17 Pro simulator, iOS 26.5: six unit tests and one UI test passed.
- UI flow: room recording, pause, resume, finish, playback control, terminate/relaunch,
  saved recording still present.
- Unit checks: word-to-speaker alignment, ambiguous overlapping turns, fallback without word timings,
  recording recovery, persisted edits, corrupt metadata isolation, backup exclusion, timestamp formatting.
- Native meeting screen visually inspected at iPhone width.
- macOS on-device speech engine: generated English and German voice samples transcribed with the
  expected sentences, word timing and nonempty speaker output. No audio transcription API used.
- Combined alternating EN/DE recording: both languages preserved, 84 words returned. Automatic speaker
  detection merged the similar synthetic voices; a known count of two yielded two speaker labels.
  This motivated the explicit participant-count setting and manual speaker correction controls.

## Limits of this evidence

Synthetic voices do not establish diarization accuracy for real people, Austrian dialect,
overlapping voices or distant microphones. The speech-engine smoke check ran on the Mac using the
same Swift adapter and pinned Core ML library; it was not a physical-iPhone benchmark.

Physical-device recording with screen lock, interruptions, 30–60 minute duration, model memory,
battery, EN/DE switching and several real speakers remains required. Apple Intelligence summaries
need a supported physical device and were not quality-benchmarked in the simulator. Authenticated
campaign analytics/account setup have not been independently retested through the native wrapper.

No production web deployment, database migration, App Store Connect upload, or TestFlight install
has been performed as part of these local checks. Signing and distribution are separate steps.
