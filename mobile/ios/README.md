# wrxs for iPhone and iPad

Open `WRXS.xcodeproj`, select scheme **WRXS**, and run on a device or simulator.
The generated project is committed; XcodeGen is only needed after changing `project.yml`.

## Included

- Native tabs for Today, Tasks, People, Results and Meetings. Workspace screens use the existing
  `https://wrxs.cc` webapp in a persistent WKWebView with the normal WRXS login. Campaign analytics
  are available under Results. No separate mobile backend or database migration is needed.
- Native room recording, input meter, pause/resume, background recording, interruption handling,
  audio import, playback and seeking.
- Local multilingual transcription (English/German included) and offline speaker diarization.
  Set a known participant count if automatic detection merges voices. Rename or add speakers,
  correct a passage or its speaker, search meetings, and export audio/text.
- Optional on-device meeting summaries and suggested actions using Apple's Foundation Models.
  Requires iOS 26+ with Apple Intelligence available. There is no paid AI API fallback.
- Calendar follow-up editor, message composer on supported devices, and system sharing.
  Phone/SMS/email links from workspace pages open the corresponding system app.

## Duo and wide-window work

See `DUO.md` for paired transcript/outcome surfaces, recording scratchpads, source-linked cards and
independently browsable workspace companions. Build 3 uses actual fold reservation geometry on
iOS 27.1+ and retains compact access on smaller displays.

## Identity and signing

| Setting | Value |
| --- | --- |
| Display name | wrxs |
| Bundle identifier | cc.wrxs.app |
| Developer team | Y56U8DFD7X |
| Version / build | 0.1.0 / 3 |
| Minimum OS | iOS 18.0 |
| Device families | iPhone and iPad |
| Suggested App Store Connect SKU | wrxs-ios |
| Signing | Automatic |

No optional Developer Portal capabilities are required by this implementation. Microphone permission
and the background audio mode are declared in `WRXS/Info.plist`. Calendar uses Apple's event editor,
not calendar reading. SMS uses the system composer; the user selects recipients and sends.

1. Register the explicit App ID `cc.wrxs.app` under the team above.
2. Create the iOS app **wrxs** in App Store Connect with that Bundle ID and SKU.
3. In Xcode → WRXS target → Signing & Capabilities, select the team and automatic signing.
4. Choose **Any iOS Device (arm64)**, then **Product → Archive**.
5. In Organizer, validate and distribute to **App Store Connect → Upload**.
6. Wait for processing, then enable the build under TestFlight and invite testers.

Xcode manages development/distribution certificates and profiles. No private signing keys are stored
in this repository. An unsigned build is not an uploadable TestFlight build.

## Storage and processing

Audio is recorded as recoverable 16 kHz mono PCM CAF (about 115 MB/hour). Metadata is saved atomically
per meeting. Audio and metadata stay in the app's local Application Support/Meetings directory and
are excluded from device backups. The directory uses protection until first authentication so an
already-started recording can continue when the screen locks. Export important meetings before
uninstalling or changing devices. Signing out of WRXS doesn't erase these device-local meetings;
this distinction is shown in the app.

Model preparation downloads large model files from Hugging Face and compiles/caches them locally
under Library/Caches/WRXSSpeech, separate from recordings and excluded from backups.
It does not upload meeting audio. Download once on Wi-Fi; caches may be evicted by iOS.
Speech and diarization run sequentially to reduce peak memory. Processing is designed for the
foreground; if iOS interrupts it, saved audio remains available to retry.

Automatic mode transcribes multilingual speech without translating it. English/German hints are
available, but script hints don't guarantee sentence-level language detection. Mixed-language
speech, dialect, quiet/distant voices and overlap need real-device testing. Speaker labels express
who spoke when; they aren't separated audio tracks or verified identities. Labels aren't remembered
across meetings. Re-transcription clears old speaker names and summaries because cluster IDs can change.

Summaries are explicit, cached drafts. Long meetings are summarised in bounded excerpts rather than
silently truncating the transcript. Tasks are suggested in the summary; this version does not
automatically create tasks in a workspace or sync private meeting transcripts into the webapp.

Workspace screens need internet access and retain existing web behaviour and access controls.
Initial account creation, email confirmation and mailbox connection setup can be completed in the
webapp. Native push notifications, a share extension, widgets, reading calendars and cross-device
meeting sync are not implemented in this version.

## Checks

```sh
xcodebuild -project WRXS.xcodeproj -scheme WRXS \
  -destination 'platform=iOS Simulator,name=WRXS QA' CODE_SIGNING_ALLOWED=NO test
```

The unit suite checks transcript-to-speaker alignment, ambiguous overlap, missing timestamps,
per-meeting persistence, recovery, corrupt metadata isolation and backup exclusion. The UI test
records, pauses/resumes, finishes, opens playback and checks persistence after relaunch.

For a real speech-engine smoke check on macOS, supply audio files you may process:

```sh
swift run --package-path SpeechKit wrxs-speech-check /path/to/english.wav /path/to/german.wav
```

This command downloads the same models once and prints transcripts, timing and speaker counts.
It uses no paid API. The command-line tool is not included in the iOS app product.

Before enabling external testers, verify on a physical iPhone: a 30–60 minute recording with screen
locking, a phone-call interruption, low storage, German/English switching, two to five real speakers,
overlap and microphone distance. Check memory and battery. Simulator and synthetic-voice checks do
not establish room-recording accuracy or physical-device performance.

## Privacy and licenses

`PrivacyInfo.xcprivacy` declares local defaults, disk-space checks and file metadata use, plus
account identifiers, contact information and user content stored by the authenticated online
workspace for app functionality. App Store Connect privacy answers must reflect the complete
service; the recorder's local processing is not a claim that the online workspace collects no data.
Model downloads expose ordinary network metadata to their host.
Review the privacy policy to cover the local recorder and user-directed exports before distribution.

FluidAudio is pinned to commit `e2097ea7cca9e1457c927d16e3aea97053f0e3b0`.
Its license and bundled third-party notices are included under `WRXS/Licenses`.
Model terms remain available from the upstream repositories referenced by FluidAudio.
