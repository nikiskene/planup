begin;
create or replace function public.wrxs_bulk_lead_tags(p_workspace uuid,p_contacts uuid[],p_tags uuid[],p_mode text default 'add')
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();contact_ids uuid[];tag_ids uuid[];added integer:=0;removed integer:=0;
begin
 if actor is null then raise exception 'Sign in to edit lead tags';end if;
 if p_mode is null or p_mode not in('add','remove','replace')then raise exception 'Choose add, remove or replace';end if;
 if coalesce(cardinality(p_contacts),0)not between 1 and 500 or array_position(p_contacts,null)is not null then raise exception 'Select between 1 and 500 leads';end if;
 if coalesce(cardinality(p_tags),0)>100 or array_position(p_tags,null)is not null then raise exception 'Choose up to 100 tags';end if;
 select array_agg(distinct value)into contact_ids from unnest(p_contacts)value;
 select coalesce(array_agg(distinct value),'{}'::uuid[])into tag_ids from unnest(coalesce(p_tags,'{}'::uuid[]))value;
 if p_mode in('add','remove')and cardinality(tag_ids)=0 then raise exception 'Choose at least one tag';end if;
 perform 1 from public.workspace_members m where m.workspace_id=p_workspace and m.user_id=actor and m.role::text in('owner','admin','contributor')and not m.only_shopping and not m.shopping_only for share;
 if not found then raise exception 'Workspace write access required';end if;
 if(select count(*)from public.crm_contacts c where c.workspace_id=p_workspace and c.id=any(contact_ids))<>cardinality(contact_ids)then raise exception 'Some selected leads are not in this workspace. Refresh and try again';end if;
 if(select count(*)from public.crm_tags t where t.workspace_id=p_workspace and t.id=any(tag_ids))<>cardinality(tag_ids)then raise exception 'Some tags are not in this workspace. Refresh and try again';end if;
 -- Consistent ordering serializes overlapping bulk changes without deadlocks.
 perform c.id from public.crm_contacts c where c.workspace_id=p_workspace and c.id=any(contact_ids)order by c.id for update;
 if p_mode in('remove','replace')then
  delete from public.crm_contact_tags ct where ct.workspace_id=p_workspace and ct.contact_id=any(contact_ids)and(p_mode='replace'or ct.tag_id=any(tag_ids));
  get diagnostics removed=row_count;
 end if;
 if p_mode in('add','replace')and cardinality(tag_ids)>0 then
  insert into public.crm_contact_tags(workspace_id,contact_id,tag_id,created_by)
   select p_workspace,c.value,t.value,actor from unnest(contact_ids)c(value)cross join unnest(tag_ids)t(value)on conflict(contact_id,tag_id)do nothing;
  get diagnostics added=row_count;
 end if;
 return jsonb_build_object('leads',cardinality(contact_ids),'added',added,'removed',removed,'mode',p_mode);
end $$;
revoke all on function public.wrxs_bulk_lead_tags(uuid,uuid[],uuid[],text)from public,anon;
grant execute on function public.wrxs_bulk_lead_tags(uuid,uuid[],uuid[],text)to authenticated;
commit;
