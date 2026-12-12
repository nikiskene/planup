begin;
create function public.wrxs_bulk_lead_status(p_workspace uuid,p_contacts uuid[],p_status text)returns integer
language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();ids uuid[];n integer;
begin
 if actor is null then raise exception 'Sign in to change lead categories';end if;
 if coalesce(cardinality(p_contacts),0)not between 1 and 500 or array_position(p_contacts,null)is not null then raise exception 'Select between 1 and 500 leads';end if;
 select array_agg(distinct value)into ids from unnest(p_contacts)value;
 perform 1 from public.workspace_members where workspace_id=p_workspace and user_id=actor and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only for share;
 if not found then raise exception 'Workspace write access required';end if;
 if p_status is not null and not exists(select 1 from public.crm_lead_statuses where workspace_id=p_workspace and key=p_status)then raise exception 'Choose an existing lead category';end if;
 if(select count(*)from public.crm_contacts where workspace_id=p_workspace and id=any(ids))<>cardinality(ids)then raise exception 'Some selected leads are not in this workspace. Refresh and try again';end if;
 perform id from public.crm_contacts where workspace_id=p_workspace and id=any(ids)order by id for update;
 update public.crm_contacts set lead_status=p_status where workspace_id=p_workspace and id=any(ids);
 get diagnostics n=row_count;return n;
end $$;
revoke all on function public.wrxs_bulk_lead_status(uuid,uuid[],text)from public,anon;
grant execute on function public.wrxs_bulk_lead_status(uuid,uuid[],text)to authenticated;
commit;
