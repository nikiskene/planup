-- Extend prospect pages and imports together; preserve private RPC permissions.
begin;
create or replace function public.wrxs_cache_prospects(p_workspace uuid,p_people jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare item jsonb; old_profile jsonb;
begin
 if jsonb_typeof(p_people) is distinct from 'array' or jsonb_array_length(p_people)>100 then raise exception 'Invalid prospect page';end if;
 -- A refreshed employer must never inherit an email at the previous company.
 for item in select value from jsonb_array_elements(p_people) order by value->>'person_id' loop
  insert into public.wrxs_prospects(workspace_id,person_id,profile) values(p_workspace,item->>'person_id',item) on conflict do nothing;
  select profile into old_profile from public.wrxs_prospects where workspace_id=p_workspace and person_id=item->>'person_id' for update;
  if old_profile->>'company_url' is distinct from item->>'company_url' or old_profile->>'company' is distinct from item->>'company' then
   update public.wrxs_prospects set email=null,email_status=null,verified_at=null,revealed_at=null,lease_id=null,lease_until=null
   where workspace_id=p_workspace and person_id=item->>'person_id';
  end if;
  update public.wrxs_prospects set profile=item,updated_at=now() where workspace_id=p_workspace and person_id=item->>'person_id';
 end loop;
end $$;
create or replace function public.wrxs_import_prospects(p_workspace uuid,p_user uuid,p_people text[])
returns jsonb language plpgsql security definer set search_path='' as $$
declare p public.wrxs_prospects%rowtype; v_id uuid; v_company uuid; v_status text; saved jsonb := '[]'::jsonb; created integer:=0; existing integer:=0;
begin
 if coalesce(array_length(p_people,1),0) not between 1 and 100 then raise exception 'Choose 1 to 100 prospects'; end if;
 if not exists(select 1 from public.workspace_members m where m.workspace_id=p_workspace and m.user_id=p_user
  and m.role::text in ('owner','admin','contributor') and not m.only_shopping and not m.shopping_only) then raise exception 'Workspace write access required'; end if;
 -- Share the capture/import lock to avoid concurrent contact duplicates.
 perform pg_advisory_xact_lock(hashtextextended('wrxs-capture:'||p_workspace::text,0));
 select key into v_status from public.crm_lead_statuses where workspace_id=p_workspace and key='new';
 for p in select * from public.wrxs_prospects where workspace_id=p_workspace and person_id=any(p_people) order by person_id for update loop
  if p.email is null or p.revealed_at is null or coalesce(p.email_status,'') not in ('verified','catch_all_valid','catch_all') then continue; end if;
  v_id:=null;
  select id into v_id from public.crm_contacts where workspace_id=p_workspace
   and (id=p.contact_id or lower(email)=lower(p.email) or (nullif(p.profile->>'linkedin_url','') is not null
    and lower(rtrim(linkedin_url,'/'))=lower(rtrim(p.profile->>'linkedin_url','/')))) order by created_at,id limit 1;
  if v_id is null then
   v_company:=null;
   if nullif(p.profile->>'company','') is not null then
    select id into v_company from public.crm_companies where workspace_id=p_workspace and lower(name)=lower(p.profile->>'company') order by created_at,id limit 1;
    if v_company is null then
     insert into public.crm_companies(workspace_id,created_by,name,website_url) values(p_workspace,p_user,p.profile->>'company',nullif(p.profile->>'company_url','')) returning id into v_company;
    end if;
   end if;
   insert into public.crm_contacts(workspace_id,created_by,company_id,first_name,last_name,email,linkedin_url,lead_status,is_active)
    values(p_workspace,p_user,v_company,nullif(p.profile->>'first_name',''),nullif(p.profile->>'last_name',''),p.email,nullif(p.profile->>'linkedin_url',''),v_status,true) returning id into v_id;
   created:=created+1;
  else existing:=existing+1;
  end if;
  update public.wrxs_prospects set contact_id=v_id,updated_at=now() where workspace_id=p_workspace and person_id=p.person_id;
  saved:=saved||jsonb_build_array(jsonb_build_object('person_id',p.person_id,'contact_id',v_id));
 end loop;
 return jsonb_build_object('created',created,'existing',existing,'saved',saved);
end $$;
commit;
