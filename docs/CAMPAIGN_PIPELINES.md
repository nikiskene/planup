# Campaign pipelines

Each campaign owns its ordered, named stage list. Stages are independent of email rules. New multistage campaigns start with an editable pipeline. Existing campaigns are unchanged until their owner pauses them, chooses **Set up pipeline**, configures the stage/rule editor, saves, and resumes explicitly.

## Stages and rules

- **Automatic** stages queue their configured email when a lead enters. Actual sending still requires a running campaign, the sending window, mailbox lease, spacing, daily cap, active/unchanged contact, and suppression/sent-tag checks.
- **Parking** stages remain stationary. If an email rule starts there, the owner can explicitly queue it from the lead card.
- **Final** stages complete the lead. A lead waiting in a parking stage does not complete the campaign automatically.
- Every email has a stable identity, a name, one or more start stages, an entry delay, and an after-send destination. A start stage belongs to at most one email rule.
- Stage names and order can change while paused. Existing emails retain their order and IDs after launch, preserving delivery history. New emails can be appended. Move leads out of a stage and clear its references before deleting it.

A useful example is:

`New leads [auto Mail 1] → Mail 1 sent [park] → Reply received [auto Mail 2] → Mail 2 sent [park] → Follow-up due [auto Mail 3] → Finished [final]`

Configure the reply transition on **Mail 1 sent**. Configure a five-day no-reply transition from **Mail 2 sent** to **Follow-up due**. The timer runs from entry into the parking stage; actual sending remains subject to the campaign schedule.

## Replies

Parking stages can advance on a human reply, or after the owner confirms the reply is interested in Analytics → Replies & outcomes. The reviewed policy is the default. Automatic replies do not advance stages. Detected opt-outs, negative replies and wrong-person suggestions do not trigger automatic advancement. Phrase-based intent detection is imperfect; reviewed approval offers more control.

Only feedback attributed to the recipient's latest sent message can activate a reply transition. Ambiguous address-only replies do not move a pipeline lead. Human replies cancel a no-reply timer; automatic replies pause the lead until manually resumed or moved.

## Manual moves and history

Cards support native drag-and-drop and an accessible Move-to selector for touch/keyboard use. Moving into an automatic sending stage prompts the owner before queueing an unsent email. Saving edits does not resume a campaign. Moving a completed campaign's lead reopens the campaign as paused.

Each email rule sends at most once to each campaign recipient. Moving backwards parks the lead with an already-sent notice rather than resending that email. Existing sent-tag protection still applies across campaigns. Unsubscribed/bounced recipients remain suppressed even if their cards are moved. Pending/uncertain sends must be resolved before moving a lead.

Enrollment, manual moves, accepted sends, reply transitions and no-reply transitions are recorded in a private stage-history table and displayed under **Recent stage moves**. Email delivery records and Interactions remain intact.

## Deployment and validation

Apply `20261212170000_campaign_pipelines.sql` after the preceding campaign migrations, then deploy `wrxs-campaigns`. The existing worker uses the updated claim/finish RPCs, so scheduled processing remains authenticated by its private worker secret. No business campaign is converted or launched by the migration.

Focused tests cover configuration validation, access controls, stage movement, automatic send/parking, reply approval, timers, duplicate prevention, stale moves, in-flight outcomes and legacy behavior. SQL fixtures in `supabase/tests/campaign_pipelines.sql` must run in an isolated fixture database, never in production.
