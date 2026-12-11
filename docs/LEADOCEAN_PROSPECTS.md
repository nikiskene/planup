# Find prospects with LeadOcean

Route: `/crm/prospects`. The Work navigation and Leads page both link to it;
mobile users find it under More. Search and import require a confirmed WRXS user
with owner/admin/contributor access in an explicitly enabled workspace. Viewers,
shopping-only members, and unrelated workspaces cannot spend the shared account's
allowance or retrieve its cached contacts.

## User workflow

1. Describe the audience and choose **Prepare search criteria**, or enter filters
   directly. Briefing extraction recognises supported country names/DACH, common
   roles, sectors, and ranges such as `50–500 employees`. It is transparent rule
   extraction, not an AI judgment of buying intent. Only the displayed criteria
   affect the search; the original briefing is not sent to LeadOcean. Exclusions
   require manual review rather than silently becoming positive criteria.
2. Edit job titles, person countries, employer keywords, industry and employee
   range. More filters includes profile keywords, excluded titles, company names
   and free text. Multiple values OR within a field; fields combine with AND.
   Company keywords describe the employer; profile keywords describe the person.
3. **Count matches** uses LeadOcean's count-only request (`count=true, limit=1`).
   **Find prospects** retrieves a page of 5, 10 or 25 people, charged per returned
   record. Verified current work emails are the default audience filter. Users
   can explicitly include confirmed or unconfirmed catch-all addresses.
4. Select people and **Retrieve work emails**. Each new lookup costs a record,
   including a miss. Cached successful lookups and misses are reused. The current
   work-email endpoint excludes former employers. Cache entries are invalidated
   when a refreshed search shows a different employer; lookup results never
   migrate to the new employer. Catch-all status stays visible.
5. **Save to Leads** imports selected prospects with qualifying revealed emails
   into the current workspace, including their companies. Matching email,
   LinkedIn URL, or existing source/contact mapping reuses a contact. Existing
   contact details and inactive status are not overwritten. New contacts use the
   workspace's `new` relationship status if it exists. Repeated imports do not
   create duplicate contacts. Imported results link to the contact detail.

Searches do not send messages or enrol contacts in campaigns. Campaigns, A/B
experiments, reply detection and sequences are separate work. There is no
personal-email lookup or bulk export in this feature.

## Runtime and data

- Supabase Edge Function: `wrxs-prospects`, explicit Supabase authentication
  inside the handler (`verify_jwt=false`).
- Server-only secret: `LEADOCEAN_API_KEY`, with `search` and `enrich` scopes.
- Server-only allowlist: `WRXS_LEADOCEAN_WORKSPACES`, comma-separated workspace
  UUIDs. The user selected only `Niki Skene`:
  `ed0d87eb-2ec0-4ca8-8e2d-92d65b305c4f`.
- `WRXS_APP_URL` determines the allowed browser origin (`https://wrxs.cc`).
- `20261211120000_leadocean_prospects.sql` adds the service-only prospect cache,
  rate counters and RPCs. Browser roles cannot read or modify the cache/RPCs
  directly. Deleting a workspace cascades its cached data.
- Search normalises provider fields into a small preview and keeps the original
  numeric person ID. The frontend cannot supply profile/email data for import.
- The complete country list comes from the live enum endpoint with `limit=500`.
  Industry values come from the live OpenAPI enum, because the industry enum
  endpoint caps responses at 500 while the full catalogue contains more entries.
  These public reference responses are cached for one hour per function instance.
- Paid provider requests time out after 20 seconds and are not automatically
  retried. Reveal operations use an exclusive one-minute row lease. A per-workspace
  60 requests/minute counter limits search/count/new lookup requests. Provider
  errors never expose API keys, raw response bodies or authentication tokens.
- If LeadOcean reports unsupported/dropped filters, rows are rejected rather
  than presented as fully matching. Capped counts and search-depth limits are
  displayed honestly. Opaque page cursors remain bound to unchanged criteria.

## Deployment and validation

Apply only the new SQL migration, then deploy:

```sh
supabase functions deploy wrxs-prospects --project-ref zvdraynveyfktpfmoetv
```

Publish the frontend through the existing Netlify deployment after checks pass.
Microsoft mailbox configuration is independent of prospect search.

Validation includes the full Vitest suite, targeted ESLint, production build,
Deno checking, and `supabase/tests/leadocean_prospects.sql` in an isolated PGlite
PostgreSQL database (including migration reruns). SQL tests cover service-only
access, workspace membership, contact/company deduplication, manual edit
preservation, changed-employer invalidation, reveal leases and rate limits.
Authenticated live backend QA uses a temporary test user and workspace. Real
LeadOcean preview/email lookup and repeated import are tested there, followed by
deletion of all QA records. Browser interaction checks also cover desktop/mobile
layouts using the real app and mocked prospect responses to avoid extra charges.
