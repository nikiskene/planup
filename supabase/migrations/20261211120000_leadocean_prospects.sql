begin;
create table if not exists public.wrxs_prospects (
 workspace_id uuid not null references public.workspaces(id) on delete cascade,
 person_id text not null check (person_id ~ '^[0-9]{1,30}$'),
 profile jsonb not null,
 email text, email_status text, verified_at text,
 revealed_at timestamptz, lease_id uuid, lease_until timestamptz,
 contact_id uuid references public.crm_contacts(id) on delete set null,
 updated_at timestamptz not null default now(),
 primary key(workspace_id,person_id)
);
create table if not exists public.wrxs_prospect_rate (
 workspace_id uuid primary key references public.workspaces(id) on delete cascade,
 window_start timestamptz not null default now(), calls integer not null default 0
);
alter table public.wrxs_prospects enable row level security;
alter table public.wrxs_prospect_rate enable row level security;
revoke all on public.wrxs_prospects,public.wrxs_prospect_rate from public,anon,authenticated;
grant all on public.wrxs_prospects,public.wrxs_prospect_rate to service_role;
create or replace function public.wrxs_prospect_allow_request(p_workspace uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare n integer;
begin
 insert into public.wrxs_prospect_rate(workspace_id,calls) values(p_workspace,1)
 on conflict(workspace_id) do update set
 calls=case when public.wrxs_prospect_rate.window_start < now()-interval '1 minute' then 1 else public.wrxs_prospect_rate.calls+1 end,
 window_start=case when public.wrxs_prospect_rate.window_start < now()-interval '1 minute' then now() else public.wrxs_prospect_rate.window_start end
 returning calls into n;
 return n <= 60;
end $$;
create or replace function public.wrxs_cache_prospects(p_workspace uuid,p_people jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare item jsonb; old_profile jsonb;
begin
 if jsonb_typeof(p_people) is distinct from 'array' or jsonb_array_length(p_people)>25 then raise exception 'Invalid prospect page';end if;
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
create or replace function public.wrxs_claim_prospect(p_workspace uuid,p_person text,p_lease uuid)
returns setof public.wrxs_prospects language sql security definer set search_path='' as $$
 update public.wrxs_prospects set lease_id=p_lease,lease_until=now()+interval '1 minute'
 where workspace_id=p_workspace and person_id=p_person and revealed_at is null
 and (lease_until is null or lease_until < now()) returning *;
$$;
create or replace function public.wrxs_import_prospects(p_workspace uuid,p_user uuid,p_people text[])
returns jsonb language plpgsql security definer set search_path='' as $$
declare p public.wrxs_prospects%rowtype; v_id uuid; v_company uuid; v_status text; saved jsonb := '[]'::jsonb; created integer:=0; existing integer:=0;
begin
 if coalesce(array_length(p_people,1),0) not between 1 and 25 then raise exception 'Choose 1 to 25 prospects'; end if;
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
revoke all on function public.wrxs_cache_prospects(uuid,jsonb),public.wrxs_prospect_allow_request(uuid),public.wrxs_claim_prospect(uuid,text,uuid),public.wrxs_import_prospects(uuid,uuid,text[]) from public,anon,authenticated;
grant execute on function public.wrxs_cache_prospects(uuid,jsonb),public.wrxs_prospect_allow_request(uuid),public.wrxs_claim_prospect(uuid,text,uuid),public.wrxs_import_prospects(uuid,uuid,text[]) to service_role;
commit;
