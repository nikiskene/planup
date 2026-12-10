begin;
-- Service-only credential tables: no browser policies or grants.
create table if not exists public.wrxs_mailboxes (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 provider text not null default 'microsoft' check (provider = 'microsoft'),
 account_id text not null, email text not null, display_name text not null default '',
 encrypted_cache text not null,
 status text not null default 'connected' check (status in ('connected', 'reconnect_required')),
 connected_at timestamptz not null default now(), last_test_at timestamptz,
 lease_id uuid, lease_until timestamptz,
 unique (user_id, provider, account_id)
);
create table if not exists public.wrxs_mailbox_oauth_states (
 state_hash text primary key, user_id uuid not null references auth.users(id) on delete cascade,
 encrypted_verifier text not null, expires_at timestamptz not null default now() + interval '10 minutes'
);
alter table public.wrxs_mailboxes enable row level security;
alter table public.wrxs_mailbox_oauth_states enable row level security;
revoke all on public.wrxs_mailboxes, public.wrxs_mailbox_oauth_states from public, anon, authenticated;
grant all on public.wrxs_mailboxes, public.wrxs_mailbox_oauth_states to service_role;
create or replace function public.wrxs_consume_mailbox_state(p_hash text, p_user uuid)
returns setof public.wrxs_mailbox_oauth_states language sql security definer set search_path = '' as $$
 delete from public.wrxs_mailbox_oauth_states where state_hash = p_hash and user_id = p_user and expires_at > now() returning *;
$$;
create or replace function public.wrxs_claim_mailbox(p_id uuid, p_user uuid, p_lease uuid, p_test boolean default false)
returns setof public.wrxs_mailboxes language sql security definer set search_path = '' as $$
 update public.wrxs_mailboxes set lease_id = p_lease, lease_until = now() + interval '2 minutes',
 last_test_at = case when p_test then now() else last_test_at end
 where id = p_id and user_id = p_user and status = 'connected'
 and (lease_until is null or lease_until < now())
 and (not p_test or last_test_at is null or last_test_at < now() - interval '1 minute') returning *;
$$;
revoke all on function public.wrxs_consume_mailbox_state(text, uuid), public.wrxs_claim_mailbox(uuid, uuid, uuid, boolean) from public, anon, authenticated;
grant execute on function public.wrxs_consume_mailbox_state(text, uuid), public.wrxs_claim_mailbox(uuid, uuid, uuid, boolean) to service_role;
commit;
