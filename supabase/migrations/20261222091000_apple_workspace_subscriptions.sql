-- Apply manually before deploying/enabling Apple billing. Stripe records remain independent.
begin;
create table public.wrxs_apple_subscriptions (
 original_transaction_id text primary key, transaction_id text not null,
 workspace_id uuid not null references public.workspaces(id) on delete restrict,
 billing_user_id uuid not null references auth.users(id) on delete restrict,
 product_id text not null, environment text not null check(environment in('Production','Sandbox')),
 expires_at timestamptz not null, revoked_at timestamptz, signed_at timestamptz not null,
 updated_at timestamptz not null default now()
);
alter table public.wrxs_apple_subscriptions enable row level security;
revoke all on public.wrxs_apple_subscriptions from public,anon,authenticated;
grant select on public.wrxs_apple_subscriptions to authenticated;
grant all on public.wrxs_apple_subscriptions to service_role;
create policy apple_subscription_read on public.wrxs_apple_subscriptions for select to authenticated using(public.wrxs_can(workspace_id,'read'));
create or replace function public.wrxs_record_apple_subscription(p_workspace uuid,p_user uuid,p_original text,p_transaction text,p_product text,p_environment text,p_expires timestamptz,p_revoked timestamptz,p_signed timestamptz)
returns void language plpgsql security definer set search_path='' as $$
declare owner_id uuid; previous public.wrxs_apple_subscriptions%rowtype; previous_found boolean;
begin
 perform 1 from public.workspaces where id=p_workspace for update;
 if not found then raise exception 'workspace_unavailable'; end if;
 select billing_user_id into owner_id from public.wrxs_billing_accounts where workspace_id=p_workspace for update;
 if owner_id is null then
   if not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=p_user and role::text in('owner','admin') and not coalesce(only_shopping,false) and not coalesce(shopping_only,false)) then raise exception 'billing_owner_required'; end if;
   insert into public.wrxs_billing_accounts(workspace_id,billing_user_id) values(p_workspace,p_user);
 elsif owner_id<>p_user then raise exception 'billing_owner_required'; end if;
 select * into previous from public.wrxs_apple_subscriptions where original_transaction_id=p_original for update;
 previous_found := found;
 if not previous_found and exists(select 1 from public.wrxs_subscriptions where workspace_id=p_workspace and status in('active','trialing') and access_until>now()) then raise exception 'stripe_subscription_active'; end if;
 if previous_found and (previous.workspace_id<>p_workspace or previous.billing_user_id<>p_user or previous.environment<>p_environment) then raise exception 'purchase_already_linked'; end if;
 if previous_found and previous.signed_at>p_signed then return; end if;
 insert into public.wrxs_apple_subscriptions(original_transaction_id,transaction_id,workspace_id,billing_user_id,product_id,environment,expires_at,revoked_at,signed_at)
 values(p_original,p_transaction,p_workspace,p_user,p_product,p_environment,p_expires,p_revoked,p_signed)
 on conflict(original_transaction_id) do update set transaction_id=excluded.transaction_id,product_id=excluded.product_id,expires_at=excluded.expires_at,revoked_at=excluded.revoked_at,signed_at=excluded.signed_at,updated_at=now()
 where public.wrxs_apple_subscriptions.workspace_id=excluded.workspace_id
   and public.wrxs_apple_subscriptions.billing_user_id=excluded.billing_user_id
   and public.wrxs_apple_subscriptions.environment=excluded.environment;
 if not found then raise exception 'purchase_already_linked'; end if;
end $$;
revoke all on function public.wrxs_record_apple_subscription(uuid,uuid,text,text,text,text,timestamptz,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.wrxs_record_apple_subscription(uuid,uuid,text,text,text,text,timestamptz,timestamptz,timestamptz) to service_role;
create or replace function public.wrxs_has_active_access(p_workspace_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select public.wrxs_can(p_workspace_id,'read') and (
 exists(select 1 from public.wrxs_subscriptions where workspace_id=p_workspace_id and status in('active','trialing') and access_until>now())
 or exists(select 1 from public.wrxs_access_grants where workspace_id=p_workspace_id and revoked_at is null and starts_at<=now() and (expires_at is null or expires_at>now()))
 or exists(select 1 from public.wrxs_apple_subscriptions where workspace_id=p_workspace_id and environment='Production' and revoked_at is null and expires_at>now()));
$$;
commit;
