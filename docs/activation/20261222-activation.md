# WRXS activation — December 22, 2026

Completed against Supabase project `zvdraynveyfktpfmoetv` and Netlify site `iacy`
(`bbf34783-b5b7-4a26-85c8-bc425841484c`, IACy team).

- Applied and recorded migrations `20261222090000_native_lost_and_found` and
  `20261222091000_apple_workspace_subscriptions` in the live migration history.
- Preserved the live access function's non-expiring grants. Previous definition is saved in
  `20261222-access-before.sql`. Apple support was added without removing existing Stripe/grant access.
- Deployed `wrxs-appstore` version 1; provider metadata reports ACTIVE. Gateway JWT verification
  is disabled intentionally: the handler verifies user identity for billing actions and Apple
  signatures for notifications. No request/purchase/OAuth flow was executed to test functionality.
- Set `WRXS_APPLE_ENABLED=false` and `WRXS_APPLE_LEDGER_INSTALLED=true`. No Apple private keys,
  product IDs or App Store ID were present or added. Purchasing is not activated.
- Published Microsoft webcredentials association through Netlify deploy `6b2aa7790d782d59a395cdb7`.
  It was made from the prior published deploy's downloaded assets plus the association and deployment
  directives, with explicit `--no-build`. No unrelated local web changes were deployed.
- The public association URL returned HTTP 200 JSON declaring `Y56U8DFD7X.cc.wrxs.app`.
- Authorized Netlify CLI with explicit user approval, linked the existing Git-connected site,
  installed 16 project skills and added project-level Codex MCP configuration. `.netlify` is ignored.
  The MCP server becomes available in a subsequent trusted Codex session in this folder.

## Remaining activation requirements

Deployed `wrxs-billing` version 19; provider metadata reports ACTIVE. Retrieved the live source
with Supabase CLI 3.7.0 and compared it with the local source before deployment. The only changes
were the Apple-ledger configuration flag and checkout guard against an active, unrevoked Production
Apple subscription. No checkout or payment was executed. The Stripe webhook was unchanged.

Apple catalog setup:
- Confirmed WRXS app `6847068549`, bundle `cc.wrxs.app`, SKU `wrxs-ios`.
- Created subscription group `22741437` (WRXS Workspace) and en-US group display name.
- Created monthly `cc.wrxs.workspace.monthly` (`6850779473`, ONE_MONTH) and annual
  `cc.wrxs.workspace.annual` (`6850780304`, ONE_YEAR). Both are level 1, same service.
- Set US prices to exactly $4/month and $40/year and Apple-equalized prices across 175 territories
  for each product. Both use UPFRONT payment for their respective renewal period. New territory
  auto-availability is off. App-level regional distribution still needs release configuration.
- Added en-US names/descriptions and workspace-binding review notes. Disabled multiseat purchases,
  restricted purchase markets to APP_STORE and left Family Sharing off; the app supports one
  purchase linked to one workspace rather than Apple's seat licensing.
- Configured production App Store Server Notifications V2 to the deployed `wrxs-appstore` URL.
- Configured server-only app ID, product IDs, issuer ID and Production environment. Sales remain off.
- Confirmed existing key `A6C9B2NP99` is an App Manager team key. With the verified team issuer,
  App Store Connect API access succeeded. It is not being installed as a receipt-verification key.
- The account holder created/downloaded dedicated In-App Purchase key `CM7WZZU9J9` (WRXS Server).
  Confirmed its registration under the expected issuer in App Store Connect. Installed the P8 as
  `WRXS_APPLE_PRIVATE_KEY` and its ID as `WRXS_APPLE_KEY_ID` through the Supabase Management API.
  Secret data was passed through process stdin, never printed, added to the repository or copied
  into the iOS app. The eight Apple configuration values matched the provider's stored SHA-256
  fingerprints. `WRXS_APPLE_ENABLED=false` and Production environment remain configured.
  This confirms stored configuration only; no Apple API receipt/purchase or notification test ran.
- Subscription review screenshots and a submitted app build remain outstanding. Nothing was
  submitted to review or released. App-level availability has not been configured.

Native Microsoft OAuth also needs a signing profile with Associated Domains enabled; publishing the
association does not update Apple provisioning or produce a new installed iOS binary.

This manual Netlify publication will be replaced by the next production-branch deployment. Include
`public/.well-known/apple-app-site-association` and its header configuration when merging to main.
No deployment lock was enabled and no repository push/CI build was triggered.

No tests or app builds were run. SQL installation and provider deployment/publication metadata were
confirmed; runtime purchase, OAuth and recovery behavior remains untested.
