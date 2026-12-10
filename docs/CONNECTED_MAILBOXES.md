# Microsoft connected mailboxes

WRXS has one multitenant Microsoft application. Users connect their own Microsoft
365 or Outlook mailbox from Settings → Connected mailboxes, independently of
WRXS login and workspace membership. Connections belong to the WRXS user, are
usable only by that user, and are not shared with workspace administrators.

This change supplies connection, reconnection, disconnection and a self-addressed
sending test. It does not implement LeadOcean searches, campaign composition,
scheduling, reply ingestion, A/B tests or sequences. Mail.Read is requested for
future reply detection; connecting does not import email. Only the authenticated
mailbox's primary address is supported initially, not arbitrary aliases or shared
mailboxes. Normal Microsoft sending restrictions still apply.

## Microsoft Entra setup (once for WRXS)

1. Register an app named `WRXS Mailboxes` in Microsoft Entra → App registrations.
2. Select **Accounts in any organizational directory and personal Microsoft
   accounts** (`AzureADandPersonalMicrosoftAccount`). Do not reuse the existing
   single-tenant application-permission email-capture credentials.
3. Under Authentication, add a **Web** redirect URI (not SPA):
   `https://wrxs.cc/mailboxes/microsoft/callback`.
   Use the identical origin as `WRXS_APP_URL` below. Each separate preview needs
   a separate app URL configuration and matching registered Web redirect URI.
4. Add delegated Microsoft Graph permissions `User.Read`, `Mail.Send`, `Mail.Read`
   and `offline_access`. Do not add application-wide mail permissions.
5. Create a client secret; copy its **value**, not the secret ID, directly into
   Supabase secrets. Set a rotation reminder before expiration.
6. Configure publisher domain, public privacy/terms URLs and publisher verification
   for production rollout. Customers' tenant policies can still require admin
   consent. Personal Microsoft accounts need an actual Outlook mailbox.

## Supabase deployment

Apply `supabase/migrations/20261210120000_connected_mailboxes.sql` to the intended
WRXS project (`zvdraynveyfktpfmoetv`) after reviewing it. It adds two service-only
RLS tables and two service-only atomic RPCs. Existing CRM and capture data are not
modified. Browser clients, workspace admins and regular users have no direct
SQL access to credentials. Use the read-only verification below after applying.

Set these **Supabase Edge Function secrets**, never VITE variables or browser code:

| Secret | Value |
| --- | --- |
| `WRXS_MICROSOFT_CLIENT_ID` | Entra Application (client) ID |
| `WRXS_MICROSOFT_CLIENT_SECRET` | Entra client secret value |
| `WRXS_MAILBOX_ENCRYPTION_KEY` | Base64-encoded random 32-byte key |
| `WRXS_APP_URL` | `https://wrxs.cc` |
| `WRXS_MAILBOXES_ENABLED` | `true` after setup is complete |

Generate the encryption key locally with `openssl rand -base64 32` and store it
securely. Do not paste it into a chat, commit it, or reuse the Supabase service key.
Keep it stable and backed up. Replacing it without migrating stored ciphertext
requires users to reconnect. Tokens use versioned AES-256-GCM envelopes bound to
the WRXS user and Microsoft account. OAuth verifiers use a separate binding.

Deploy only the new function:

```sh
supabase functions deploy wrxs-mailboxes --project-ref zvdraynveyfktpfmoetv
```

Its gateway JWT check is disabled in `config.toml` because the handler validates
Supabase identity itself. Every operation requires a confirmed WRXS user. OAuth
completion is a POST from the signed-in callback page, using a single-use
10-minute state bound to the initiating user plus PKCE. The browser also verifies
the initiating tab/session. Microsoft token exchange and refresh use MSAL Node
7.2.4 in the Edge runtime; validate the deployed runtime as part of activation.
No Microsoft access or refresh token is returned to the frontend.

The frontend publishes through the existing Netlify deployment. No Microsoft
secret or `LEADOCEAN_API_KEY` is needed in the frontend or Netlify build.
Settings reports awaiting activation until the server configuration is enabled.
If the function or migration is missing, it reports a loading error with retry.
List/disconnect remain available when the activation flag is off.

## Read-only SQL verification

```sql
select tablename, rowsecurity
from pg_tables where schemaname = 'public'
and tablename in ('wrxs_mailboxes', 'wrxs_mailbox_oauth_states');

select table_name, grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
and table_name in ('wrxs_mailboxes', 'wrxs_mailbox_oauth_states');
-- Must show no grants for anon/authenticated/PUBLIC.

select routine_name, grantee, privilege_type
from information_schema.routine_privileges
where routine_schema = 'public'
and routine_name in ('wrxs_consume_mailbox_state', 'wrxs_claim_mailbox');
-- Only owner and service_role may execute.
```

## Activation QA

1. Sign into WRXS, open Settings and connect Microsoft. Verify consent and the
   exact mailbox address on return; the WRXS login can be different.
2. Click **Send test to myself**. Check Inbox and Sent Items. The UI reports
   Microsoft acceptance, not confirmed delivery. No arbitrary recipient endpoint
   is exposed by this change; no messages are sent merely by connecting.
3. Use a second WRXS account and verify it cannot list, test or disconnect the
   first account's mailbox, even when both belong to the same workspace.
4. Connect an account from another Microsoft tenant and a personal Outlook
   account. Test admin-consent restrictions and Microsoft consent cancellation.
5. Replay a consumed callback and attempt completion under another WRXS account:
   both must fail. An expired request must require a fresh connection.
6. Disconnect, then verify the mailbox is gone and cannot be tested. WRXS deletes
   its encrypted token cache; it does not globally revoke Microsoft's consent.
   Users can additionally remove WRXS in their Microsoft app permissions page.
7. Force token expiry/revocation in a test tenant. Verify silent refresh or a
   reconnect prompt. Test repeated self-tests (one-minute cooldown) and concurrent
   requests. Never blindly retry a send after an ambiguous provider timeout.

MSAL cache refresh is serialized per connection using a short database lease;
rotated credentials are saved before sending. Disconnect cannot be undone by an
in-flight cache update. A message already accepted/in flight cannot be recalled
by disconnect. The two-minute lease outlives bounded network calls. Expired OAuth
states are removed on the next connect attempt; all data is deleted on WRXS user
deletion through foreign-key cascades. Reconnection replaces a connection's cache.

## Validation for this change

- Full Vitest suite: 82 tests passed, including 16 mailbox service/HTTP tests.
- Production Vite build passed; existing bundle-size advisory remains.
- New mailbox files pass ESLint; Deno type-check and local handler startup pass.
- Isolated PostgreSQL (PGlite) applied the migration twice and passed
  `supabase/tests/connected_mailboxes.sql`, including role permissions and leases.
- Full frontend TypeScript check has the same pre-existing errors as unchanged
  `origin/main` at `e6a618a`; the mailbox change adds no errors.
- These checks do not establish deployment, Microsoft consent, mailbox delivery,
  or authenticated multi-user production QA. Activation still requires access to
  the WRXS Supabase project and the Entra registration/secrets above.
