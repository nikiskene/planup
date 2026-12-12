begin;
create table public.wrxs_saved_searches(
 id uuid primary key default gen_random_uuid(), workspace_id uuid not null references public.workspaces(id)on delete cascade,
 created_by uuid not null references auth.users(id), name text not null check(length(name)between 1 and 100),
 brief text not null default '' check(length(brief)<=4000), filters jsonb not null,
 created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table public.wrxs_prospect_jobs(
 id uuid primary key default gen_random_uuid(),workspace_id uuid not null references public.workspaces(id)on delete cascade,
 created_by uuid not null references auth.users(id),search_id uuid references public.wrxs_saved_searches(id)on delete set null,
 name text not null, filters jsonb not null, tag_id uuid references public.crm_tags(id)on delete set null,
 status text not null default 'paused' check(status in('running','paused','stopped','completed')),
 target integer check(target between 1 and 100000), search_daily integer not null check(search_daily between 1 and 10000),
 search_weekly integer not null check(search_weekly between 1 and 100000),enrich_daily integer not null check(enrich_daily between 1 and 2000),
 enrich_weekly integer not null check(enrich_weekly between 1 and 10000),
 total_created integer not null default 0,total_existing integer not null default 0,total_checked integer not null default 0,
 cursor text, search_after timestamptz not null default now(), next_run_at timestamptz not null default now(),last_message text not null default 'Ready to start',
 lease_id uuid,lease_until timestamptz,created_at timestamptz not null default now(),updated_at timestamptz not null default now()
);
create table public.wrxs_prospect_job_items(
 job_id uuid not null references public.wrxs_prospect_jobs(id)on delete cascade,person_id text not null,
 status text not null default 'pending' check(status in('pending','done','skipped')),created_at timestamptz not null default now(),
 primary key(job_id,person_id)
);
create table public.wrxs_prospect_job_usage(
 job_id uuid not null references public.wrxs_prospect_jobs(id)on delete cascade,day date not null,
 search integer not null default 0,enrich integer not null default 0,primary key(job_id,day)
);
create table public.wrxs_prospect_job_events(
 id uuid primary key default gen_random_uuid(),job_id uuid not null references public.wrxs_prospect_jobs(id)on delete cascade,
 message text not null,created_at timestamptz not null default now()
);
create index on public.wrxs_prospect_jobs(next_run_at)where status='running';
create index on public.wrxs_prospect_job_items(job_id,status,created_at);
create index on public.wrxs_prospect_job_events(job_id,created_at desc);
alter table public.wrxs_saved_searches enable row level security;
alter table public.wrxs_prospect_jobs enable row level security;
alter table public.wrxs_prospect_job_items enable row level security;
alter table public.wrxs_prospect_job_usage enable row level security;
alter table public.wrxs_prospect_job_events enable row level security;
revoke all on public.wrxs_saved_searches,public.wrxs_prospect_jobs,public.wrxs_prospect_job_items,public.wrxs_prospect_job_usage,public.wrxs_prospect_job_events from public,anon,authenticated;
grant all on public.wrxs_saved_searches,public.wrxs_prospect_jobs,public.wrxs_prospect_job_items,public.wrxs_prospect_job_usage,public.wrxs_prospect_job_events to service_role;
-- One outstanding tick per account; owners must still be writable workspace members.
create function public.wrxs_prospect_job_claim(p_lease uuid,p_workspaces uuid[])returns setof public.wrxs_prospect_jobs
language plpgsql security definer set search_path='' as $$
declare j public.wrxs_prospect_jobs%rowtype;
begin
 perform pg_advisory_xact_lock(hashtextextended('wrxs-prospect-worker',0));
 if exists(select 1 from public.wrxs_prospect_jobs where lease_until>now())then return;end if;
 select * into j from public.wrxs_prospect_jobs where status='running' and workspace_id=any(p_workspaces)
 and next_run_at<=now() order by next_run_at,created_at for update skip locked limit 1;
 if j.id is null then return;end if;
 if not exists(select 1 from public.workspace_members where workspace_id=j.workspace_id and user_id=j.created_by
 and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only)or j.tag_id is null then
 update public.wrxs_prospect_jobs set status='paused',last_message='Workspace access or destination tag missing'where id=j.id;return;end if;
 if j.target is not null and j.total_created>=j.target then update public.wrxs_prospect_jobs set status='completed',last_message='Lead target reached'where id=j.id;return;end if;
 return query update public.wrxs_prospect_jobs set lease_id=p_lease,lease_until=now()+interval '2 minutes',updated_at=now()where id=j.id returning *;
end $$;
-- Reserve before the external call. Failed/uncertain calls conservatively keep their reservation.
create function public.wrxs_prospect_job_budget(p_job uuid,p_lease uuid,p_kind text,p_amount integer)returns integer
language plpgsql security definer set search_path='' as $$
declare j public.wrxs_prospect_jobs%rowtype; d date:=(now()at time zone 'UTC')::date;today integer;week integer;n integer;
begin
 select * into j from public.wrxs_prospect_jobs where id=p_job for update;
 if j.lease_id is distinct from p_lease or j.lease_until<=now()or j.status<>'running' then return 0;end if;
 if p_kind not in('search','enrich')or p_amount not between 1 and 100 then raise exception 'Invalid budget';end if;
 select coalesce(sum(case when day=d then case when p_kind='search'then search else enrich end else 0 end),0),
 coalesce(sum(case when p_kind='search'then search else enrich end),0)into today,week from public.wrxs_prospect_job_usage where job_id=p_job and day>=date_trunc('week',d::timestamp)::date;
 n:=greatest(0,least(p_amount,(case when p_kind='search'then j.search_daily else j.enrich_daily end)-today,(case when p_kind='search'then j.search_weekly else j.enrich_weekly end)-week));
 if n>0 then insert into public.wrxs_prospect_job_usage(job_id,day,search,enrich)values(p_job,d,case when p_kind='search'then n else 0 end,case when p_kind='enrich'then n else 0 end)
 on conflict(job_id,day)do update set search=public.wrxs_prospect_job_usage.search+excluded.search,enrich=public.wrxs_prospect_job_usage.enrich+excluded.enrich;end if;
 return n;
end $$;
-- All writes are fenced by the current lease. A concurrent pause/stop is preserved.
create function public.wrxs_prospect_job_finish(p_job uuid,p_lease uuid,p_message text,p_wait integer default 60,p_created integer default 0,p_existing integer default 0,p_checked integer default 0,p_pause boolean default false)returns boolean
language plpgsql security definer set search_path='' as $$
begin
 update public.wrxs_prospect_jobs set total_created=total_created+greatest(p_created,0),total_existing=total_existing+greatest(p_existing,0),total_checked=total_checked+greatest(p_checked,0),
 status=case when status<>'running'then status when p_pause then 'paused' when target is not null and total_created+greatest(p_created,0)>=target then 'completed'else status end,
 next_run_at=now()+make_interval(secs=>greatest(10,least(p_wait,604800))),last_message=left(p_message,300),lease_id=null,lease_until=null,updated_at=now()
 where id=p_job and lease_id=p_lease;
 if not found then return false;end if;
 insert into public.wrxs_prospect_job_events(job_id,message)values(p_job,left(p_message,300));
 delete from public.wrxs_prospect_job_events where job_id=p_job and id not in(select id from public.wrxs_prospect_job_events where job_id=p_job order by created_at desc limit 100);
 return true;
end $$;
revoke all on function public.wrxs_prospect_job_claim(uuid,uuid[]),public.wrxs_prospect_job_budget(uuid,uuid,text,integer),public.wrxs_prospect_job_finish(uuid,uuid,text,integer,integer,integer,integer,boolean)from public,anon,authenticated;
grant execute on function public.wrxs_prospect_job_claim(uuid,uuid[]),public.wrxs_prospect_job_budget(uuid,uuid,text,integer),public.wrxs_prospect_job_finish(uuid,uuid,text,integer,integer,integer,integer,boolean)to service_role;
-- Import and job progress are one transaction, including duplicate handling and the tag.
create function public.wrxs_prospect_job_import(p_job uuid,p_lease uuid,p_person text)returns jsonb
language plpgsql security definer set search_path='' as $$
declare j public.wrxs_prospect_jobs%rowtype;r jsonb;label text;
begin
 select * into j from public.wrxs_prospect_jobs where id=p_job for update;
 if j.lease_id is distinct from p_lease or j.lease_until<=now()or j.status<>'running' then return '{}'::jsonb;end if;
 if j.target is not null and j.total_created>=j.target then return '{}'::jsonb;end if;
 if not exists(select 1 from public.wrxs_prospect_job_items where job_id=p_job and person_id=p_person and status='pending')then return '{}'::jsonb;end if;
 select name into label from public.crm_tags where id=j.tag_id and workspace_id=j.workspace_id for share;
 if label is null then raise exception 'Destination tag missing';end if;
 perform pg_advisory_xact_lock(hashtextextended('wrxs-capture:'||j.workspace_id::text,0));
 if exists(select 1 from public.wrxs_prospects p join public.crm_contacts c on c.workspace_id=p.workspace_id and (c.id=p.contact_id or lower(c.email)=lower(p.email)) where p.workspace_id=j.workspace_id and p.person_id=p_person)then r:=jsonb_build_object('created',0,'existing',1,'saved','[]'::jsonb);
 elsif exists(select 1 from public.wrxs_prospects where workspace_id=j.workspace_id and person_id=p_person and email_status in('verified','catch_all_valid'))then
 r:=public.wrxs_import_prospects_tagged(j.workspace_id,j.created_by,array[p_person],label);
 else r:=jsonb_build_object('created',0,'existing',0,'saved','[]'::jsonb);end if;
 update public.wrxs_prospect_job_items set status='done'where job_id=p_job and person_id=p_person;
 update public.wrxs_prospect_jobs set total_created=total_created+(r->>'created')::integer,total_existing=total_existing+(r->>'existing')::integer,total_checked=total_checked+1 where id=p_job;
 return r;
end $$;
revoke all on function public.wrxs_prospect_job_import(uuid,uuid,text)from public,anon,authenticated;
grant execute on function public.wrxs_prospect_job_import(uuid,uuid,text)to service_role;
create function public.wrxs_prospect_job_next(p_job uuid,p_lease uuid)returns setof public.wrxs_prospects
language plpgsql security definer set search_path='' as $$
declare j public.wrxs_prospect_jobs%rowtype;p public.wrxs_prospects%rowtype;n integer:=0;
begin
 select * into j from public.wrxs_prospect_jobs where id=p_job for update;
 if j.lease_id is distinct from p_lease or j.lease_until<=now()or j.status<>'running'then return;end if;
 for p in select c.* from public.wrxs_prospect_job_items i join public.wrxs_prospects c on c.workspace_id=j.workspace_id and c.person_id=i.person_id
 where i.job_id=p_job and i.status='pending' order by i.created_at,i.person_id limit 100 loop
  if exists(select 1 from public.crm_contacts c where c.workspace_id=j.workspace_id and (c.id=p.contact_id or (p.email is not null and lower(c.email)=lower(p.email)) or
   (nullif(p.profile->>'linkedin_url','')is not null and lower(rtrim(c.linkedin_url,'/'))=lower(rtrim(p.profile->>'linkedin_url','/')))))then
   update public.wrxs_prospect_job_items set status='skipped'where job_id=p_job and person_id=p.person_id;
   update public.wrxs_prospect_jobs set total_existing=total_existing+1 where id=p_job;
  else return next p;n:=n+1;if n>=5 then return;end if;end if;
 end loop;
end $$;
revoke all on function public.wrxs_prospect_job_next(uuid,uuid)from public,anon,authenticated;
grant execute on function public.wrxs_prospect_job_next(uuid,uuid)to service_role;
commit;
