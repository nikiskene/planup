# Web release - December 22, 2026

- Expanded the homepage to cover the existing web routes: Today/tasks, notes, CRM people and
  companies, opportunities/follow-ups, prospect search, campaigns/pipelines, analytics, Microsoft
  mailboxes/signatures, BCC capture, dues, shopping, QR tools, browser compression, offline
  tasks/notes and workspace permissions. Added About and FAQ sections and clearer pricing.
- Preserved US $4/month and $40/year per workspace. Sending and prospect service limits are
  disclosed; no App Store availability or unlimited provider usage is claimed.
- Shared dark branded account shell covers login/signup, confirmation/password reset, workspace
  creation and workspace selection. Existing authentication/confirmation requirements remain.
- Added Dues to web navigation. Checkout UI reads live price catalog amounts, recognises valid
  Production Apple access, hides duplicate checkout and offers Apple management. Existing server
  guard still enforces the duplicate-subscription rule. Workspace switches invalidate billing UI.
- Public support address remains wrxs@iacy.com. No private Niki email was found in the customer
  frontend/static source. User-owned connected mailboxes remain per account.

## Live configuration finding

Read Supabase Auth configuration directly: smtp_host, smtp_sender_name and smtp_admin_email are
unset; hook_send_email_enabled=false; rate_limit_email_sent=2; email confirmation is on. Custom
outgoing account mail is not configured. Public signup and recovery therefore remain a launch
blocker until a sending service is connected. WRXS_POSTMARK_INBOUND_TOKEN authenticates inbound
capture webhooks in wrxs-email-capture; it is not evidence of an outgoing Postmark SMTP credential.
No SMTP credentials were invented, copied from other apps or exposed. Email verification was not
weakened. Vault metadata supplied by the user contains only the campaign scheduler secret.

Edge Function secret names are recorded separately without their values. No test accounts,
confirmation/reset emails, checkout sessions or purchases were created. No tests, local builds or
screen automation ran. The Git-connected Netlify production deployment performs its normal build.
