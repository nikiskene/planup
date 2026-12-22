// Established Apple library performs signature, certificate-chain and bundle/environment validation.
import { AppStoreServerAPIClient, Environment, SignedDataVerifier } from 'npm:@apple/app-store-server-library@4.0.0';
import { Buffer } from 'node:buffer';
const base = Deno.env.get('SUPABASE_URL') || '';
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
const anon = Deno.env.get('SUPABASE_ANON_KEY') || '';
const bundle = 'cc.wrxs.app';
const sandbox = Deno.env.get('WRXS_APPLE_ENVIRONMENT') === 'Sandbox';
const environment = sandbox ? Environment.SANDBOX : Environment.PRODUCTION;
const appID = Number(Deno.env.get('WRXS_APPLE_APP_ID') || 0);
const products = (Deno.env.get('WRXS_APPLE_PRODUCT_IDS') || '').split(',').map(s => s.trim()).filter(Boolean);
const issuer = Deno.env.get('WRXS_APPLE_ISSUER_ID') || '';
const keyID = Deno.env.get('WRXS_APPLE_KEY_ID') || '';
const privateKey = (Deno.env.get('WRXS_APPLE_PRIVATE_KEY') || '').replace(/\\n/g, '\n');
const enabled = Deno.env.get('WRXS_APPLE_ENABLED') === 'true';
const sandboxWorkspaces = new Set((Deno.env.get('WRXS_APPLE_SANDBOX_WORKSPACES') || '').split(',').map(s => s.trim()));
const credentialReady = appID > 0 && products.length === 2 && !!(issuer && keyID && privateKey);
const configured = enabled && credentialReady;
const uuid = (value: unknown): value is string => typeof value === 'string' && /^[a-f0-9-]{36}$/i.test(value);
let roots: Promise<Buffer[]> | undefined;
async function verifier() {
  roots ??= Promise.all(['AppleRootCA-G2.cer', 'AppleRootCA-G3.cer'].map(async name => {
    const result = await fetch(`https://www.apple.com/certificateauthority/${name}`, { signal: AbortSignal.timeout(15000) });
    if (!result.ok) throw new Error('apple_trust_unavailable');
    return Buffer.from(await result.arrayBuffer());
  })).catch(error => { roots = undefined; throw error; });
  return new SignedDataVerifier(await roots, true, environment, bundle, appID);
}
async function db<T>(path: string, body?: unknown): Promise<T> {
  const response = await fetch(`${base}/rest/v1/${path}`, { method: body === undefined ? 'GET' : 'POST', headers: { apikey: service, Authorization: `Bearer ${service}`, 'Content-Type': 'application/json' }, body: body === undefined ? undefined : JSON.stringify(body), signal: AbortSignal.timeout(20000) });
  if (!response.ok) throw new Error('apple_billing_database_unavailable');
  const text = await response.text(); return text ? JSON.parse(text) : null;
}
async function reconcile(signed: string, workspace: string, user: string) {
  const check = await verifier();
  const receipt = await check.verifyAndDecodeTransaction(signed);
  if (receipt.appAccountToken?.toLowerCase() !== workspace.toLowerCase() || !receipt.originalTransactionId || !products.includes(receipt.productId || '')) throw new Error('purchase_workspace_mismatch');
  if (sandbox && !sandboxWorkspaces.has(workspace)) throw new Error('sandbox_workspace_required');
  const client = new AppStoreServerAPIClient(privateKey, keyID, issuer, bundle, environment);
  const status = await client.getAllSubscriptionStatuses(receipt.originalTransactionId);
  const latest = status.data?.flatMap(group => group.lastTransactions || []).find(item => item.originalTransactionId === receipt.originalTransactionId);
  if (!latest?.signedTransactionInfo) throw new Error('apple_subscription_unavailable');
  const current = await check.verifyAndDecodeTransaction(latest.signedTransactionInfo);
  if (current.appAccountToken?.toLowerCase() !== workspace.toLowerCase() || current.originalTransactionId !== receipt.originalTransactionId || !products.includes(current.productId || '') || !current.expiresDate || !current.transactionId || !current.signedDate) throw new Error('purchase_workspace_mismatch');
  let expires = current.expiresDate;
  let active = latest.status === 1;
  if (latest.status === 4 && latest.signedRenewalInfo) {
    const renewal = await check.verifyAndDecodeRenewalInfo(latest.signedRenewalInfo);
    if (renewal.originalTransactionId === current.originalTransactionId && renewal.gracePeriodExpiresDate && renewal.gracePeriodExpiresDate > Date.now()) {
      expires = Math.max(expires, renewal.gracePeriodExpiresDate); active = true;
    }
  }
  const revoked = current.revocationDate || (active ? null : Date.now());
  await db('rpc/wrxs_record_apple_subscription', { p_workspace: workspace, p_user: user, p_original: current.originalTransactionId, p_transaction: current.transactionId, p_product: current.productId, p_environment: sandbox ? 'Sandbox' : 'Production', p_expires: new Date(expires).toISOString(), p_revoked: revoked ? new Date(revoked).toISOString() : null, p_signed: new Date(current.signedDate).toISOString() });
  return { accepted: true, workspace_id: workspace, environment: sandbox ? 'Sandbox' : 'Production', active: !revoked && expires > Date.now() };
}
Deno.serve(async req => {
  const reply = (value: unknown, status = 200) => Response.json(value, { status, headers: { 'Cache-Control': 'no-store' } });
  try {
    if (req.method !== 'POST') return reply({ error: 'method_not_allowed' }, 405);
    const raw = await req.text(); if (raw.length > 96000) return reply({ error: 'request_too_large' }, 413);
    const body = JSON.parse(raw);
    if (body.signedPayload) {
      if (!credentialReady || typeof body.signedPayload !== 'string') return reply({ error: 'apple_billing_not_configured' }, 503);
      const check = await verifier(); const notification = await check.verifyAndDecodeNotification(body.signedPayload);
      if (!notification.data?.signedTransactionInfo) return reply({ received: true });
      const receipt = await check.verifyAndDecodeTransaction(notification.data.signedTransactionInfo);
      if (!receipt.originalTransactionId || !uuid(receipt.appAccountToken)) throw new Error('invalid_notification');
      const rows = await db<{ billing_user_id: string; workspace_id: string }[]>(`wrxs_apple_subscriptions?original_transaction_id=eq.${encodeURIComponent(receipt.originalTransactionId)}&select=billing_user_id,workspace_id`);
      if (!rows[0]) return reply({ error: 'purchase_not_linked_yet' }, 503);
      await reconcile(notification.data.signedTransactionInfo, rows[0].workspace_id, rows[0].billing_user_id);
      return reply({ received: true });
    }
    const authorization = req.headers.get('Authorization') || '';
    const auth = await fetch(`${base}/auth/v1/user`, { headers: { apikey: anon, Authorization: authorization }, signal: AbortSignal.timeout(15000) });
    if (!auth.ok) return reply({ error: 'unauthorized' }, 401);
    const user = await auth.json(); const workspace = body.workspace_id;
    if (!uuid(workspace) || !user.email_confirmed_at) return reply({ error: 'invalid_workspace_or_account' }, 403);
    const members = await db<{ role: string; only_shopping: boolean; shopping_only: boolean }[]>(`workspace_members?workspace_id=eq.${workspace}&user_id=eq.${user.id}&select=role,only_shopping,shopping_only`);
    if (!members[0] || !['owner', 'admin'].includes(members[0].role) || members[0].only_shopping || members[0].shopping_only) return reply({ error: 'billing_owner_required' }, 403);
    const accounts = await db<{ billing_user_id: string }[]>(`wrxs_billing_accounts?workspace_id=eq.${workspace}&select=billing_user_id`);
    const canManage = !accounts[0] || accounts[0].billing_user_id === user.id;
    const stripe = await db<unknown[]>(`wrxs_subscriptions?workspace_id=eq.${workspace}&status=in.(active,trialing)&access_until=gt.${encodeURIComponent(new Date().toISOString())}&select=id`);
    if (body.action === 'status') {
      let installed = false;
      try { await db(`wrxs_apple_subscriptions?workspace_id=eq.${workspace}&select=product_id&limit=1`); installed = true; } catch { /* No purchases before the migration is installed. */ }
      return reply({ ready: configured && installed && canManage && !stripe.length && (!sandbox || sandboxWorkspaces.has(workspace)), product_ids: configured ? products : [], can_manage: canManage, stripe_active: !!stripe.length, environment: sandbox ? 'Sandbox' : 'Production' });
    }
    if (body.action !== 'verify' || !configured || !canManage || stripe.length || typeof body.signed_transaction !== 'string') return reply({ error: 'apple_purchase_unavailable' }, 409);
    return reply(await reconcile(body.signed_transaction, workspace, user.id));
  } catch { return reply({ error: 'apple_verification_unavailable' }, 503); }
});
