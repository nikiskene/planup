begin;
create function public.wrxs_import_prospects_tagged(p_workspace uuid,p_user uuid,p_people text[],p_tag_name text default null)returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;tag uuid;person jsonb;label text:=nullif(btrim(p_tag_name),'');
begin
 if length(label)>80 then raise exception 'Category name too long';end if;
 -- The existing import validates membership, scopes sources and serializes CRM writes.
 result:=public.wrxs_import_prospects(p_workspace,p_user,p_people);
 if label is not null then
  select id into tag from public.crm_tags where workspace_id=p_workspace and lower(name)=lower(label) order by created_at,id limit 1;
  if tag is null then
   if not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=p_user and(role::text in('owner','admin')or can_manage_members))then raise exception 'Ask a workspace manager to create this category';end if;
   insert into public.crm_tags(workspace_id,created_by,name)values(p_workspace,p_user,label)returning id into tag;
  end if;
  for person in select value from jsonb_array_elements(result->'saved')loop
   insert into public.crm_contact_tags(workspace_id,contact_id,tag_id,created_by)values(p_workspace,(person->>'contact_id')::uuid,tag,p_user)on conflict do nothing;
  end loop;
 end if;
 return result||jsonb_build_object('tag_id',tag,'tag_name',label);
end $$;
revoke all on function public.wrxs_import_prospects_tagged(uuid,uuid,text[],text)from public,anon,authenticated;
grant execute on function public.wrxs_import_prospects_tagged(uuid,uuid,text[],text)to service_role;
commit;
