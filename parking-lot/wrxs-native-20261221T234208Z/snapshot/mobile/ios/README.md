# wrxs for iPhone and iPad

Open `WRXS.xcodeproj`, select scheme **WRXS**, and run on a device or simulator.
The generated project is committed; XcodeGen is only needed after changing `project.yml`.

## Included

- Native SwiftUI Today, Tasks, People, contact details, Results, Notes, Shopping and core workspace
  settings, including workspace selection. Core campaign management is native; advanced campaign
  routing, rich-text editing and connected-service setup use the existing `https://wrxs.cc` webapp in session-isolated WKWebViews after native SwiftUI login.
  Campaign analytics are under Results. No separate mobile backend or database migration is needed.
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

## Native account entry (December 21)

- Login, password-reset request, session restoration and Account/sign-out UI are native SwiftUI.
  The branded dark login does not load `/auth` in WebKit. Password reset links still finish on
  the existing WRXS website; account creation remains available on the website.
- Login uses the same Supabase Auth project and public client key as wrxs.cc, subject to its
  existing rate limits. Passwords are never persisted. Sessions are stored in the device Keychain
  with `AfterFirstUnlockThisDeviceOnly` accessibility and refreshed on launch.
- During the workspace migration, the native session seeds a shared nonpersistent WebKit store,
  restricted to the WRXS main frame. Web token refreshes update Keychain. Sign-out removes the
  native credential and discards these workspace views; it attempts server revocation, with
  immediate local sign-out even offline. Local recordings are retained and available before login.
- The native navigation dock, workspace shortcuts and Account screen remain available across tabs.
  Workspace page contents are still web-based; this change does not claim a fully native workspace.
- No tests, builds, simulator sessions or runtime validation were performed for this change,
  as requested. Xcode project generation only registers the new Swift source files.

## Native Today and Tasks (December 21)

Today and Tasks now read and write the existing Supabase tables directly using the signed-in
user's bearer token and existing database access rules. No backend migration is required.

- Today groups overdue and due-today tasks using the stored calendar date, as the website does.
  Its Relationships view carries across due follow-ups, 30-day reconnect reminders, never-contacted
  people, missing dates and unclassified status rules. Email history is counted only with the
  existing `home_email_contact_evidence` RPC. Relationship reminder failures are shown explicitly.
  Contact details and CRM actions still open the existing web workspace in a sheet.
- Tasks includes status/category filters, search, completion/reopening, and a native editor for
  title, description, priority, next step, category, due date, waiting-for, estimate and energy.
  Delete requires confirmation. Assignment and CRM linkage are preserved on edits.
- Workspace selection is saved per account and passed to remaining web surfaces. Shopping-only
  memberships cannot use native tasks. Creation, editing and P0 controls honor membership flags;
  the server remains the final authority. Writes include `updated_at` to detect conflicting edits.
- This initial native task implementation is online only. It does not import the web app's
  IndexedDB cache or queue offline writes. Successful responses update the shared native task list;
  foregrounding, pull-to-refresh and closing a web shortcut refresh from the service. No live
  realtime subscription is claimed. Native and remaining web sessions exchange refreshed tokens.
- No tests, builds, simulator sessions or runtime validation were performed. XcodeGen only
  regenerated source references. Earlier validation records do not cover these new screens.

## Native People and contact details (December 21)

- People uses SwiftUI with name/email/phone/company search, active/passive/all filters,
  custom relationship statuses and company filtering. Create and edit contact information,
  active state, company/deal links and relationship status without loading the website.
- Both Today relationship reminders and People open native contact details. Details include
  email/call/message/HTTPS LinkedIn actions, linked tasks, tags and paginated activity history.
  Opening another app does not send anything automatically or log contact.
- Add/remove existing tags using the established per-contact tag RPC. Log actual contact,
  unanswered attempts and internal notes separately. Unlike the web Home checkbox, native
  activity logging leaves follow-up tasks open; the form says so explicitly.
- Native follow-up scheduling reuses the website's stable reminder ID, updates/consolidates
  current reminders with conflict checks and reports partial consolidation failures.
  Archived reminders are excluded from open tasks and attention.
- Contact edits and deletion check the original updated_at value. Workspace changes invalidate
  stale reads; all requests use the account token and server RLS. Contact deletion requires
  confirmation. These screens require internet; no offline write queue is implemented.
- Bulk contact changes, tag creation, company/deal management and editing/deleting historical
  interactions remain available in the web app. History here is read-only apart from new logs.
- No tests, builds, simulator sessions or runtime validation were performed for this change.
  Project generation only registered the new Swift files. Earlier validation does not cover it.

## Native Results and campaign analytics (December 21)

- Results now uses SwiftUI and Apple Charts, not a WKWebView. It calls the established
  authenticated `wrxs-campaigns` analytics endpoint, which scopes data to the signed-in
  campaign creator and active workspace. No backend migration or deployment is required.
- Filter by campaign or campaign creation period. Metrics remain lifetime totals; daily
  UTC event activity covers the last 90 days. Archived campaigns remain selectable.
- Overview includes coverage-aware open/click rates, accepted sends, attributed replies,
  recorded meetings/conversions, daily trends, campaign totals and attribution/coverage health.
  Acceptance is not confirmed inbox delivery. Engagement signals and manually recorded outcomes
  remain distinct. Missing denominators display a dash rather than a fabricated percentage.
- Comparisons includes A/B rates and 95% Wilson intervals, sent-stage/revision snapshots,
  link destinations and sending-time buckets. No automatic winner or causal claim is made.
- Reply evidence, intent totals, saved AI reports and experiment lessons are displayed natively.
  Manual recipient outcomes can be recorded after a submitted send using the existing endpoint;
  clearing counted milestones requires confirmation. CSV export uses the native Files interface
  and escapes spreadsheet formula prefixes.
- Creating/running campaigns, intent review, wording-feature comparisons, new AI reports and
  editing experiment lessons remain in web analytics. This screen does not request new AI reports
  or include reply excerpts in any new AI request. These screens require an internet connection.
- All five primary tabs now render native content. Remaining web tools open only when explicitly
  selected from shortcuts. This does not claim that every tool in WRXS has been migrated.
- No tests, builds, simulator sessions or runtime validation were performed. XcodeGen only
  registered source files. Previous validation records do not cover these changes.

## Native Notes

- The workspace menu now opens SwiftUI Notes, with headline/body search, category filtering,
  creation, editing, confirmed deletion and system sharing. Existing task links are preserved
  because edits only write headline, body and category.
- Requests use the existing signed-in account and workspace access rules. Shopping-only
  memberships cannot open Notes; write controls require a writable membership.
- Updates and deletions match the original updated_at value. A rejected or conflicting save
  retains the draft and offers sharing a copy. Leaving an edited draft requires confirmation.
- Notes are online only in this version. Pull to refresh or return to the foreground to reload.
  No offline write queue, backend change or deployment is included.
- No tests, builds, simulator sessions or runtime validation were performed, as requested.
  XcodeGen only registered the new source file.

## Native Shopping

- Shopping now opens SwiftUI from the workspace menu. Browse active/archived lists, search lists
  and item names, create/rename lists, archive/restore them, and share a list with the system sheet.
- Add items with debounced suggestions from the existing get_shopping_suggestions RPC. Missing
  suggestions never block manual entry. Draft text remains after failed saves; leaving it requires
  confirmation. Creation keeps a stable draft ID to prevent duplicates after lost responses.
- Checking an item writes the existing is_checked/checked_by/checked_at fields. Bought items remain
  visible and can be returned to the list. The web Shopping checkbox now uses these same fields,
  rather than deleting records, and displays checked items after pending items.
- Item editing/deletion and list management require shopping-write permission or an admin role.
  Add/check permissions are handled separately; shopping-only users retain their explicit flags.
  Deleting an item requires confirmation. Archived lists are read-only until restored.
- All requests use the account token, workspace ID and existing database access rules. Existing
  records are changed with filters matching their previous values; no shopping schema migration
  or backend deployment is included. Foregrounding and pull-to-refresh reload the lists.
- This version is online only and has no realtime subscription or offline write queue.
- No tests, builds, simulator sessions or runtime validation were performed, as requested.
  XcodeGen only registered source files. Web changes are local and have not been published.

## Native Workspace Settings

- The workspace menu now opens SwiftUI settings for the workspace name/photo address, your
  display name, the member directory and permissions, categories, Lead tags and relationship
  statuses. HTTPS photo addresses are saved without automatically loading external images.
- Workspace edits require an administrator role. Category/catalog/member management honors
  manager permission and existing server rules. Own/admin memberships are read-only in the
  native editor; eligible members can be Contributor, Viewer or shopping-only. Task,
  administration and shopping permissions have separate controls and an access review before save.
- Adding a member uses the existing add_member_by_email RPC for registered accounts. No email
  invitation is sent. Known existing members are directed to their permission editor.
- Built-in categories/statuses are locked. Custom statuses include the Home attention rule and
  a built-in fallback when deleting. Tag deletion uses wrxs_delete_lead_tag so affected campaign
  rules and running campaigns receive the existing server-side treatment, with that effect
  disclosed before confirmation. Category deletion retains tasks and notes.
- Profile/workspace/member edits match updated_at. Catalog edits match the old name and
  updated_at where available. Failed saves keep drafts. New catalog drafts retain an ID to
  recover a saved row after an uncertain response. Destructive catalog actions require confirmation.
- Mailboxes/signatures, email capture/subject rules, subscription and Lost & Found open the
  existing web settings in the same authenticated workspace. These specialised controls are not
  yet native. Settings reload after those sheets close; closing native settings refreshes workspace
  membership, task/category data and People catalogs.
- This implementation is online only. No schema migration, backend or web deployment is included.
  No tests, builds, simulator sessions or runtime validation were performed, as requested.
  XcodeGen only registered source files.

## Native Campaign Management

- The workspace menu now opens native active/archived campaign browsing with pagination and
  search within loaded campaigns. Create Regular, A/B or Multistage drafts through wrxs-campaigns.
- Native editing covers name, connected sending mailbox, sender details, experiment brief,
  tracking, start date, time zone, sending hours/weekdays, pacing, subjects and plain-text bodies.
  Existing pipeline routing, tag rules, delays and rich bodies are preserved. Rich-text bodies
  and advanced pipeline structures remain editable through the existing web editor.
- Native audiences include paginated contact search, selection of up to 500 contacts and tag-based
  addition, using existing eligibility/suppression rules. Adding recipients to running campaigns
  requires confirmation because it can schedule sending. Recipient removal is draft-only; other
  campaigns offer stop-follow-ups. Displayed recipients are limited to the API's 500-record detail.
- Saved messages/schedule are visible before explicit launch/resume confirmation. Pause, cancel,
  archive and restore use existing server controls. Saving a draft never launches it. No actual
  campaign, recipient or sending state was changed while implementing these screens.
- The editor re-fetches its original snapshot before saving to detect intervening edits; the
  existing API does not provide atomic version-conditional save, so this is not a transactional
  concurrency guarantee. Failed saves retain the draft. An uncertain create asks users to refresh
  before retrying, because campaign creation has no idempotency key.
- Advanced pipeline routing/movement, full audience/delivery review, uncertain-send resolution,
  tag automation editing, stage creation and rich-text composition remain in the existing web UI.
  These controls are not claimed as native. Results remains the native analytics screen.
- All requests use the account's existing authenticated campaign API and workspace scope.
  No backend migration or deployment is included. XcodeGen only registered source files.
  No builds, tests, simulator sessions or runtime validation were performed, as requested.

## Native Advanced Pipeline Routing

- Campaign editing now includes pipeline setup from existing messages, named/reordered stages,
  automatic/parking/final behaviour, the initial stage, reviewed/any-human reply policies,
  no-reply destinations and timers, and each email's start stages, sent destination and entry delay.
- Multistage campaigns can append email rules. Drafts can remove rules; after launch existing
  email IDs and order remain unchanged. Referenced stages cannot be removed locally; the server
  additionally blocks deleting stages still occupied by leads. Setup mirrors the web stage pairs
  and preserves sent history via the established save endpoint.
- Local validation checks stage references and names, unique email start stages and distinct
  after-send destinations. Saves retain the existing snapshot check and server validation;
  configuration saves can affect future scheduling and are not an atomic version-conditional save.
- A native stage-grouped board supports recipient search, manual movement, explicit email queueing
  and recent stage history. Each action requires confirmation, explains potential sending, and
  supplies expected_stage to the existing stale-move guard. Blocked/review recipients cannot be
  queued from this board. No campaign or recipient was changed during implementation.
- Board data retains the API limits of 500 recipients and 100 recent events. Rich-text editing,
  full delivery review and uncertain-send resolution still use the existing web editor.
- No backend changes, migrations or deployment. No builds, tests, simulator sessions or runtime
  validation were performed, as requested. XcodeGen only registered the new source file.

## In-app Rich-text Campaign Messages

- Every message variant now opens an in-app rich-text composer from the native campaign editor.
  SwiftUI controls provide bold, italic, underline, bullet/numbered lists, HTTPS links, unlink,
  undo/redo and insertion of the five supported personalisation fields.
- The editing surface is a local contenteditable document in an isolated WKWebView, not the
  hosted WRXS website. It has no remote scripts, fonts, images or network connections. HTML
  import/paste/export uses a tag allowlist; links require HTTPS without embedded credentials.
  Navigation, dropped content and embedded resources are blocked. Input is parsed in an inert
  template before allowed nodes are copied. The server still sanitises HTML on campaign save.
- Apply updates body/body_html only in the selected variant's local draft. Saving the campaign
  remains separate. Closing an unchanged composer preserves the original HTML byte for byte;
  editing normalises it to the supported formatting. Other message/routing fields are retained.
- Pending edits require discard confirmation. The composer captures the final document before
  Apply and checks the existing text/HTML size limits. No campaign save or send was performed.
- No backend changes or deployment. No builds, tests, simulator sessions or runtime validation
  were performed, as requested. XcodeGen only registered source files.

## Native Delivery Review and Uncertain Sends

- Campaign details now opens native Delivery history and review. Search loaded recipients, filter
  for attention, inspect delivery IDs, message indices, statuses, error codes, created/accepted
  times, recipient state and scheduled next attempt. Microsoft acceptance is distinguished from
  confirmed inbox delivery.
- Mark-as-sent requires explicit verification in the sending mailbox’s Sent Items. Rejected-send
  retry is offered only for an unambiguous failed current message with no unknown/submitting
  delivery or accepted current message. Unknown sends never receive a retry control.
- Resume-after-auto-reply and stop-follow-ups use the established review/stop actions. Each
  resolution explains the effect and requires confirmation; resuming/retrying can queue mail.
- Actions re-fetch evidence and compare recipient status/message index and delivery IDs/statuses
  before mutation. The existing server API has no atomic expected-delivery-version parameter;
  this client preflight does not eliminate races between refresh and mutation. Server integration
  is unchanged. Ambiguous/multiple historical failures are conservatively left for further review.
- After an uncertain mutation response, resolution controls remain unavailable until refresh.
  Mutations are never automatically retried. A saved update followed by a failed refresh is
  reported separately so users can reload without replaying the action.
- The API supplies up to 500 recipients and the newest 5,000 deliveries. Reaching the delivery cap
  disables sent/retry/resume resolution because evidence may be incomplete; stop remains
  available. This screen does not claim complete history beyond those limits.
- No real campaigns, recipients or deliveries were mutated during implementation. No schema
  migration, backend or web deployment. No builds, tests, simulator sessions or runtime validation
  were performed, as requested. XcodeGen only registered source files.

## Native Campaign Tag Automation

- Campaign editing now includes searchable tag selection for additions/removals after first-email
  acceptance and extra audience exclusions, matching existing server fields. Campaign details
  displays the saved rules for review. Each rule accepts up to 20 existing workspace tags.
- Adding/removing the same tag is prevented; unavailable saved tags remain visible and can be
  explicitly cleared on drafts. Save validation detects missing, conflicting or duplicate tags.
- The existing database trigger restricts automation edits to draft campaigns, so paused/launched
  rules are read-only. This preserves current server behaviour without a backend migration.
- Product text explains acceptance versus delivery, unchanged tags after failed/uncertain sends,
  shared sent-tag duplicate protection and explicit audience enrollment. Picker changes affect
  only the local campaign draft until Save; no contacts/tags/campaigns were mutated during work.
- No backend or web deployment. No builds, tests, simulator sessions or runtime validation were
  performed, as requested. XcodeGen only registered source files.

## Native Reply-intent Review

- Results → Replies & outcomes now opens a native intent-review sheet for attributed feedback.
  Search loaded excerpts or show only unreviewed records. Excerpts, event kind, attribution,
  timestamp and suggested/previously reviewed classification remain visible.
- The eight supported server labels are available. Confirming requires acknowledgement that
  the original reply was checked plus an explicit confirmation of possible pipeline effects.
  Intent classification is separate from recorded outcomes and does not itself unsubscribe or
  suppress an address. No original email is opened or sent automatically.
- Confirmation re-fetches campaign analytics, compares the feedback evidence, then calls the
  existing review_intent action. Pipeline transitions remain server-controlled. Reclassification
  does not undo an already completed stage move; the interface explains that behaviour.
- The existing API has no atomic expected-feedback-version argument. Preflight detects observed
  changes but is not a transactional concurrency guarantee. A record outside the current limited
  analytics window must be refreshed before review; this screen does not claim complete history.
- Uncertain mutations are not automatically retried. The review sheet requires closing and
  refreshing after an error; old analytics are cleared after a save or uncertain write response.
- No feedback was changed or campaign actions triggered during implementation. No backend
  changes or deployment. No builds, tests, simulator sessions or runtime validation were performed.
  XcodeGen only registered source files.
