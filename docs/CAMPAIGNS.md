# Campaigns, CRM navigation and mail settings

## Navigation

Desktop navigation explicitly groups **Leads, Companies, Find prospects,
Campaigns and Opportunities** under **CRM**. Smaller screens have a visible
Open navigation button and a full CRM drawer. Mobile bottom navigation includes
CRM and Campaigns directly. More remains scrollable. Mail settings has its own
navigation item at `/settings/mail`.

## Prospect categories

Save to Leads opens a category dialog. Existing `crm_tags` names are offered;
workspace managers may type a new one. `wrxs_import_prospects_tagged` wraps the
existing atomic import and assigns `crm_contact_tags` in the same transaction,
including already existing contacts. No parallel list taxonomy is introduced.
Campaign audiences can be enrolled using these same tags or individual Leads.

## Campaign workflow

At `/crm/campaigns`, create a regular (one message), A/B (one message with two
variants) or multistage campaign (up to ten stages). Drafts never send. Configure
the connected sending mailbox, subject/body, sender identity/postal address,
start time, sending time zone/window/weekdays, mailbox cap and spacing. Review
personalisation and the mailbox signature in Preview, save the draft, add its
audience, then use **Review launch → Launch campaign** to authorise actual sends.

Supported fields: `{{first_name}}`, `{{last_name}}`, `{{name}}`, `{{company}}`,
`{{email}}`. Unknown fields are rejected; missing contact values become empty
text. Campaign messages use plain message text rendered safely as HTML, plus the
selected mailbox's rich HTML signature, sender details and unsubscribe link.
MIME includes a plain-text alternative and List-Unsubscribe headers. Signature
settings are per mailbox, not shared between users. Signature edits affect later
sends; campaign message content/audience is immutable after launch.

A/B recipients are assigned a balanced random A/B split once at launch. Stats
show audience, Microsoft acceptance, human replies and bounces by variant.
There is no automatic winner, open tracking, click tracking or claim of
statistical significance. Acceptance is not confirmed delivery. Multistage
waits are relative to acceptance of the previous stage, then respect the sending
window. Each stage is its own email; threaded reply-style messages are not
claimed.

Recipients are deduplicated by normalised email. Inactive/missing contacts,
changed email addresses, workspace suppressions, revoked workspace write access,
other users' mailboxes, pauses and cancellations are checked before sending.
Existing contact details are not overwritten. The default mailbox cap is 25/day,
maximum 100; the strictest active campaign cap applies across that mailbox. UTC
midnight resets the cap. Sends are at least two minutes apart. Microsoft limits
still apply independently.

## Scheduler and delivery safety

`wrxs-campaign-worker` runs every minute through `pg_cron` + `pg_net`. A random
scheduler secret is stored in Supabase Edge secrets and encrypted Vault; the
cron job references its Vault name rather than embedding its value. This is
application infrastructure, not a Codex automation.

Each tick processes one mailbox, refreshing its MSAL credentials under the
existing exclusive mailbox lease. It scans mail since the last completed
watermark, with a two-minute overlap. Up to two 100-message pages are processed
per tick; pagination is persisted. No send happens until the scan completes.
Only matching campaign signals are persisted, not general inbox contents.

A direct message from a recipient after the first send conservatively stops
follow-ups, even if its subject is unrelated. Detected automatic replies hold
that recipient for manual resumption. Delivery reports from postmaster/mailer-
daemon are inspected for recipient addresses and suppress bounced addresses.
Messages moved within the mailbox are covered by scanning `/me/messages`.
Completed campaigns are monitored for replies for 30 days. Provider reports,
auto-reply heuristics and messages removed before scanning have practical limits;
this is not a guarantee of detecting every possible bounce/automatic response.

Before each Graph request, SQL reserves a unique recipient/stage outbox entry.
Accepted sends advance atomically and add one CRM interaction. A deterministic
Message-ID supports Sent Items reconciliation when preserved by Microsoft.
Timeouts, ambiguous 5xx outcomes and stale submitting entries are held for review,
never blindly retried. The UI offers marking an uncertain message sent only
after the user checks Sent Items, or stopping the recipient. Definite rejected
sends can be explicitly retried. A Microsoft 429 backs off according to
Retry-After with a minimum 60-second delay; after five rejections it needs review.
Pausing/disconnecting cannot recall a request already in flight.

Unsubscribe links open `/unsubscribe` for confirmation. One-click list-unsubscribe
POSTs target the Edge Function directly. Tokens are unguessable and never
returned in campaign dashboard responses. Unsubscribing suppresses the address
across that workspace's campaigns. Manual recipient stopping affects that
campaign only. A/B and sequence work requires recipients to remain eligible.

## Rich signatures and images

Mail settings supports bold, italic, underline, bullets, links, secure image URLs,
image uploads, raw HTML editing and a preview. Both browser preview and server
storage sanitise HTML. Scripts, event handlers, executable URLs and unsafe CSS
are removed. Images must use HTTPS. The `wrxs-mail-signatures` bucket is public
for email recipient access, allows PNG/JPEG/WebP/GIF up to 2 MB, and restricts
writes/deletion to the authenticated user's UUID folder. Do not store confidential
material as a signature image. Mailbox connection tests also include the signature.

## Deployment

Apply migrations in timestamp order: campaign tables, prospect categories, mail
signatures, then campaign backoff. These are additive migrations; the initial
campaign table migration deliberately fails on a name collision. Do not rerun it
against an installed schema. Deploy `wrxs-campaigns`, `wrxs-campaign-worker`, the
updated `wrxs-mailboxes` and `wrxs-prospects`.

Set a random `WRXS_CAMPAIGN_WORKER_SECRET` in Edge secrets and the matching Vault
secret named `wrxs_campaign_worker_secret`. Apply
`supabase/proposals/campaign_worker_schedule.sql`. Set
`WRXS_CAMPAIGNS_ENABLED=true` only after deployment and validation. Existing
Microsoft scopes (User.Read, Mail.Read, Mail.Send, offline_access) suffice.
No mailbox reconnection or broader read/write mail permission is requested.

Validation uses mocked transport for dispatch (no real emails), isolated
PostgreSQL SQL tests, and a temporary live authenticated QA workspace for draft
editing, category audiences/imports, signature sanitisation, image upload and
responsive navigation. Delete QA users/workspace and uploaded test images after
verification. Live delivery from the user's real mailbox remains a separate
check when the user chooses to launch a campaign.
