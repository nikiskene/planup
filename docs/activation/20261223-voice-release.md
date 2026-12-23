# Meeting voice recognition and web access — December 23, 2026

Recording and transcription remain native iOS. The new /meetings web route provides private
recording playback/download, transcript TXT export/copy, passage corrections, speaker naming
and merging, summaries, notes, and outcome editing. Work navigation includes Meetings.

## Sync and access

In iOS, open a meeting and choose Make available in this workspace on the web. This explicit
first upload publishes the audio as browser-playable M4A plus transcript/notes/outcomes privately
to the recording owner's account in the chosen workspace. Existing local recordings are not
silently uploaded. Subsequent edits sync while the app is open. Web edits download on foreground,
workspace selection, or Sync with web. Cross-account/workspace uploads are refused.

Migration 20261223120000_meeting_sync adds owner-only meeting reads, authenticated workspace
permission checks, a private audio bucket with owner/workspace policies, and revision-checked
writes. Direct authenticated table updates and anonymous reads are denied. Concurrent edits
produce a conflict rather than silently overwrite text. Local and web drafts can be exported
before explicitly taking the remote version. Local deletion does not delete the web copy.

## Voices and summaries

Voice profiles remain device-local. Only explicitly confirmed clean passages train profiles;
previous examples for a corrected passage/audio interval are revoked before relearning.
Web passage corrections can queue learning and “This is me”; iOS learns them after syncing.
A speaker rename or merge alone does not confirm every passage as acoustic training material.
Uncertain matches retain generic labels, and detected overlapping voices do not train profiles.

The deployed wrxs-meeting-summary function authenticates the user, uses owner RLS, rate-limits
requests per meeting, and uses the existing configured OpenAI service only when the user clicks
Generate AI summary. The UI and privacy notice disclose transcript transmission. It saves only
if the meeting revision still matches. Inputs over 120,000 characters are explicitly refused;
use the on-device iOS summary for those. Manual summary editing also remains available.

## Release validation

- Initial signed iOS 1.0 (4) archive passed before adding sync. Fixed the new speech manager's
  Swift concurrency handoff and two existing campaign editor layout compile errors.
- Supabase migration was applied and recorded; read-only provider verification confirmed RLS,
  a private bucket, no anonymous table reads, no direct user table updates, and JSON RPC returns.
- Summary function deployed with its own bearer-user check. Existing AI key was present;
  no credentials were printed, placed in the repository, or added to the app.
- Web npm run build passed. Full typecheck remains blocked by 31 existing errors in legacy
  CRM/settings/shopping/schema code; none are in the new Meetings page or meeting client.
- Existing production webapp was rebuilt as Netlify 6b2bae9619fec194672a9523 before the clarified
  web post-processing scope. The final feature deployment and iOS upload are recorded below.
- No real-device recording/recognition, paid AI request, or user meeting mutation was performed
  during validation. Real-recording recognition and cross-device acceptance remain user checks.
