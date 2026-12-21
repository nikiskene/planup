# Two surfaces, one piece of work

Build 3 introduces paired working surfaces for the Duo inner display and sufficiently wide iPad
windows. Neither half is reserved for navigation. The tab dock stays small, below the work.

| Context | First surface | Second surface |
| --- | --- | --- |
| Recording a room | Recorder, input level, pause/resume | Scratchpad, questions, timestamped bookmarks |
| Reviewing a meeting | Transcript, speakers, playback | Decisions, actions, questions, owners and dates |
| Working through tasks | Existing WRXS task screen | Notes or another selected WRXS screen |
| Reviewing campaign results | Existing analytics, with its filters | Campaign details, or another independent analytics view |
| Preparing for a conversation | Existing contact record | Notes, tasks or campaigns |

## The useful connection

Use **Keep** beside a transcript passage to create an action, decision or question on the other
surface. The card keeps a snapshot of the original words, source passage ID and audio timestamp.
Edit the next step, assign an owner, choose a date, mark it complete, or prepare a calendar event.
Use **Source** to jump back to the conversation and play the corresponding audio. Keeping the same
passage twice as the same kind focuses the existing card instead of making a duplicate.

During recording, **Mark** saves the current recording timestamp without pausing. The note can be
completed immediately or reviewed later. No live transcription is implied by these bookmarks.

Outcomes remain local, like the recordings. They are included in text exports but aren't silently
added to a shared workspace or sent to another person. Calendar and message actions open reviewable
system editors. No additional AI calls are needed for keeping or editing outcomes.

## Fold and window behaviour

The layout reads the current SwiftUI window geometry and size class. On iOS 27.1+, it queries
`GeometryProxy.reservedRegions(kind: .division, options: .includeInactive)`, including the reported
margins. Content frames are placed outside the actual reserved fold band. A horizontal fold can
produce an upper/lower arrangement; a vertical fold produces two side-by-side work areas.

With enough regular-width space and no reported division, the work areas are equal-width columns.
On a narrow display or narrow iPad window, meeting review uses a Conversation/Outcomes switch.
Following a source link opens Conversation; keeping a passage opens Outcomes. The views remain in
one stable container, with selection and persisted work retained as geometry changes. Keyboard
appearance alone doesn't force a wide window back to one column.

The web companion has its own navigation and filters, using the same persistent website data store
as the primary screen. Sign-in remains in the primary surface; the companion refreshes after sign-in.
Each side can be scrolled and browsed independently. Changing tabs chooses a sensible initial pair;
the companion's menu can change it. Hidden companion screens aren't treated as a second navigation
sidebar.

## References

- [Apple: Prepare your app for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111461/)
- [Apple: Strike a pose with adaptive layouts](https://developer.apple.com/videos/play/tech-talks/111463/)

Test evidence and limitations are recorded in `VALIDATION.md`. Unit tests cover fold-band avoidance,
tabletop placement, narrow-window fallback, keyboard-size geometry and backwards-compatible local
metadata. They don't replace testing physical folds, keyboard behaviour or authenticated web sessions.
