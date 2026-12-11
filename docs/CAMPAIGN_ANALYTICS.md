# Campaign analytics

Open CRM → Analytics (`/crm/analytics`), or Analytics inside a campaign. Results are private to the campaign creator and active workspace. Archived campaigns remain available; deleted campaigns are removed from the dashboard, while their send history and duplicate-protection receipts remain stored.

## Measurement

- Lifetime metrics can be filtered by campaign creation date. Daily event activity covers 90 days in UTC. Send-time buckets use the campaign sending time zone captured with the message.
- Sent recipients means Microsoft accepted at least one message for that campaign recipient. Accepted messages counts stages separately. Acceptance does not confirm inbox delivery.
- Opens and clicks count distinct campaign recipients with recorded events; their rates use recipients covered by the corresponding tracking setting. Known automated requests are excluded. Privacy proxies, image blocking, forwarded links and unidentified security scanners still affect these signals.
- Public callbacks use random tokens, stored HTTP(S) destinations, five-minute event deduplication and separate automation flags. HEAD requests do not create events. No tracking IP addresses or raw user agents are stored.
- Tracking and template snapshots apply to future prepared sends only. Historical opens/clicks cannot be reconstructed. The send snapshot is immutable, including A/B assignment, stage, template revision, time zone and tracking options.
- Message references identify replies where possible. Address-only fallback is used only when there is one possible campaign. Ambiguous replies stop follow-ups for safety but receive no campaign performance credit. The dashboard distinguishes thread attribution, address-only attribution and unattributed/legacy status signals.
- Bounce detection and automatic-reply detection depend on recognizable mailbox notifications. Reply previews can be incomplete. Current intent classification is an English/German phrase heuristic, clearly marked for human review.
- Meetings, interest and conversions require manually recorded outcomes. Milestone timestamps/history survive later progression; selecting `none` clears counted milestones while preserving the audit history.
- A/B rates include 95% Wilson intervals and do not declare a winner automatically. Comparisons across campaigns, stages, send times and wording features are observational and can reflect audience, timing or maturity differences.

## Learning

Add an experiment/audience brief in campaign settings. In Analytics:

1. Review performance, A/B intervals, send revisions, link destinations and timing.
2. Review suggested reply intents and record evidenced outcomes.
3. Generate an OpenAI learning report. Selected-campaign reports also receive prior campaign summaries, captured wording and saved workspace lessons for context.
4. Copy a recommendation into the experiment notebook, review it and save the hypothesis, observation and next test. Saved lessons are used in later reviews.

Reports never edit or launch campaigns. They are suggestions grounded in a bounded evidence sample, not independently verified conclusions. The report records its sample scope.

The default request includes redacted templates, aggregate metrics, intent totals and lessons. Raw reply excerpts are excluded unless explicitly enabled. Excerpts can be previewed; addresses, URLs and phone patterns are removed, but names or other details can remain. OpenAI requests set `store: false` and use a strict JSON schema. At most ten reports per user per day and one per minute can be requested.

## Operations

Apply `20261212020000_campaign_analytics.sql` after the preceding campaign migrations. Deploy `wrxs-campaign-track`, `wrxs-campaigns`, and `wrxs-campaign-worker`. The tracking callback has JWT verification disabled and exposes no private campaign reads; the other authenticated/private boundaries remain enforced in their handlers.

Set `OPENAI_API_KEY` in Supabase Secrets. `WRXS_ANALYSIS_MODEL` optionally overrides the default `gpt-4.1-mini`. Never put either API credentials or service-role credentials in browser code.

Tracking toggles and experiment briefs can be edited in drafts or while paused. Saving remains paused; resuming is explicit. No additional Microsoft permissions are required beyond the existing delegated mailbox connection.

Validation includes the campaign and analytics Vitest suites, isolated SQL integration fixtures in `supabase/tests`, and desktop/mobile browser flows. SQL fixtures must run in a disposable fixture database, never in production.
