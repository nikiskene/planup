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

## Build 3 paired work surfaces

- Eleven unit tests passed, including fold-band avoidance, horizontal/tabletop placement, compact
  fallback, keyboard-size geometry, source-card persistence/deduplication and build-2 metadata decoding.
- The existing recording UI test passed after the initial paired-layout implementation.
- Additional UI tests cover keeping a passage, returning to its source and simultaneous wide surfaces.
  Their subsequent run was blocked before execution by a simulator AX-loaded timeout while the host
  Mac was locked. They are not recorded as passed.
- Device Hub manual controls also reported the Mac lock. Full Duo inner/outer/folded pose checks,
  iPad visual checks, physical keyboard/fold behaviour and authenticated paired web browsing remain
  pending. The implementation uses the SDK's real ReservedRegion API; geometry unit tests are not
  evidence that physical folded poses have been exercised.

- Build 3 unsigned arm64 iPhone Release archive succeeded; archived Bundle ID, build number, iPad
  orientations, app icon and privacy manifest were checked before installation in the Xcode folder.
