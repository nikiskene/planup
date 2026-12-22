CREATE OR REPLACE FUNCTION public.wrxs_has_active_access(p_workspace_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select public.wrxs_can(p_workspace_id,'read') and (
    exists(select 1 from public.wrxs_subscriptions s where s.workspace_id=p_workspace_id
      and s.status in ('active','trialing') and s.access_until>now())
    or exists(select 1 from public.wrxs_access_grants g where g.workspace_id=p_workspace_id
      and g.revoked_at is null and g.starts_at<=now()
      and (g.expires_at is null or g.expires_at>now()))
  );
$function$
