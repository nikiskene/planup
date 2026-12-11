begin;
create table public.wrxs_campaigns (
 id uuid primary key default gen_random_uuid(),workspace_id uuid not null references public.workspaces(id) on delete cascade,
 created_by uuid not null references auth.users(id) on delete cascade,mailbox_id uuid references public.wrxs_mailboxes(id) on delete set null,
 name text not null,kind text not null check(kind in ('regular','ab','sequence')),steps jsonb not null,
 sender_details text not null default '',status text not null default 'draft' check(status in ('draft','running','paused','completed','cancelled')),
 start_at timestamptz not null default now(),time_zone text not null default 'Europe/Vienna',window_start int not null default 9 check(window_start between 0 and 23),
 window_end int not null default 17 check(window_end between 1 and 24),weekdays int[] not null default array[1,2,3,4,5],
 daily_limit int not null default 25 check(daily_limit between 1 and 100),interval_minutes int not null default 2 check(interval_minutes between 2 and 1440),
 error_code text,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),check(window_end>window_start)
);
create table public.wrxs_campaign_recipients (
 id uuid primary key default gen_random_uuid(),campaign_id uuid not null references public.wrxs_campaigns(id) on delete cascade,
 workspace_id uuid not null references public.workspaces(id) on delete cascade,contact_id uuid references public.crm_contacts(id) on delete set null,
 email text not null,data jsonb not null,variant int not null default 0 check(variant in(0,1)),step int not null default 0,
 status text not null default 'active' check(status in ('active','completed','replied','bounced','unsubscribed','stopped','auto_reply','needs_review')),
 next_at timestamptz not null default now(),first_sent_at timestamptz,last_sent_at timestamptz,
 unsubscribe_token uuid not null unique default gen_random_uuid(),error_code text,unique(campaign_id,email)
);
create table public.wrxs_campaign_deliveries (
 id uuid primary key default gen_random_uuid(),campaign_id uuid not null references public.wrxs_campaigns(id) on delete cascade,
 recipient_id uuid not null references public.wrxs_campaign_recipients(id) on delete cascade,step int not null,
 status text not null check(status in('submitting','accepted','unknown','failed')),message_id text not null unique,
 subject text,body text,error_code text,created_at timestamptz not null default now(),accepted_at timestamptz,unique(recipient_id,step)
);
create table public.wrxs_email_suppressions (
 workspace_id uuid not null references public.workspaces(id) on delete cascade,email text not null,reason text not null,created_at timestamptz not null default now(),primary key(workspace_id,email)
);
create table public.wrxs_campaign_sync (
 mailbox_id uuid primary key references public.wrxs_mailboxes(id) on delete cascade,since_at timestamptz not null default now(),cursor text,cutoff_at timestamptz,last_complete_at timestamptz
);
create index wrxs_campaign_due on public.wrxs_campaign_recipients(campaign_id,next_at) where status='active';
alter table public.wrxs_campaigns enable row level security;alter table public.wrxs_campaign_recipients enable row level security;
alter table public.wrxs_campaign_deliveries enable row level security;alter table public.wrxs_email_suppressions enable row level security;alter table public.wrxs_campaign_sync enable row level security;
revoke all on public.wrxs_campaigns,public.wrxs_campaign_recipients,public.wrxs_campaign_deliveries,public.wrxs_email_suppressions,public.wrxs_campaign_sync from public,anon,authenticated;
grant all on public.wrxs_campaigns,public.wrxs_campaign_recipients,public.wrxs_campaign_deliveries,public.wrxs_email_suppressions,public.wrxs_campaign_sync to service_role;

create function public.wrxs_campaign_control(p_id uuid,p_user uuid,p_action text) returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;
begin
 select * into c from public.wrxs_campaigns where id=p_id and created_by=p_user for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=c.workspace_id and user_id=p_user and role::text in ('owner','admin','contributor') and not only_shopping and not shopping_only) then raise exception 'Campaign access required';end if;
 if p_action in ('launch','resume') then
  if (p_action='launch' and c.status<>'draft') or(p_action='resume' and c.status<>'paused') then raise exception 'Campaign cannot start in this state';end if;
  if not exists(select 1 from public.wrxs_mailboxes where id=c.mailbox_id and user_id=p_user and status='connected') then raise exception 'Connect your mailbox first';end if;
  if length(btrim(c.sender_details))<10 then raise exception 'Sender identity and postal address required';end if;
  if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c.id and status='active') then raise exception 'Add eligible recipients first';end if;
  if p_action='launch' then
   with assignments as(select id,(row_number()over(order by random())-1)%2 as v from public.wrxs_campaign_recipients where campaign_id=c.id)
    update public.wrxs_campaign_recipients r set variant=case when c.kind='ab' then a.v::int else 0 end,next_at=greatest(now(),c.start_at) from assignments a where r.id=a.id;
   insert into public.wrxs_campaign_sync(mailbox_id,since_at) values(c.mailbox_id,now()-interval '2 minutes') on conflict do nothing;
  end if;
  update public.wrxs_campaigns set status='running',error_code=null,updated_at=now() where id=c.id;
 elsif p_action='pause' and c.status='running' then update public.wrxs_campaigns set status='paused',updated_at=now() where id=c.id;
 elsif p_action='cancel' and c.status in('draft','paused','running') then
  update public.wrxs_campaigns set status='cancelled',updated_at=now() where id=c.id;
  update public.wrxs_campaign_recipients set status='stopped' where campaign_id=c.id and status='active';
 else raise exception 'Invalid campaign action';end if;
end $$;

create function public.wrxs_campaign_add(p_id uuid,p_user uuid,p_contacts uuid[] default null,p_tag uuid default null) returns integer language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;n integer;
begin
 select * into c from public.wrxs_campaigns where id=p_id and created_by=p_user and status='draft' for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=c.workspace_id and user_id=p_user and role::text in('owner','admin','contributor') and not only_shopping and not shopping_only) then raise exception 'Draft campaign access required';end if;
 if p_tag is not null and not exists(select 1 from public.crm_tags where id=p_tag and workspace_id=c.workspace_id) then raise exception 'Category not in this workspace';end if;
 insert into public.wrxs_campaign_recipients(campaign_id,workspace_id,contact_id,email,data)
 select c.id,c.workspace_id,t.id,lower(btrim(t.email)),jsonb_build_object('first_name',coalesce(t.first_name,''),'last_name',coalesce(t.last_name,''),'name',btrim(concat_ws(' ',t.first_name,t.last_name)),'email',lower(btrim(t.email)),'company',coalesce(co.name,''))
 from public.crm_contacts t left join public.crm_companies co on co.id=t.company_id and co.workspace_id=t.workspace_id
 where t.workspace_id=c.workspace_id and t.is_active and t.email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
 and ((p_tag is not null and exists(select 1 from public.crm_contact_tags ct where ct.workspace_id=c.workspace_id and ct.contact_id=t.id and ct.tag_id=p_tag)) or(p_tag is null and t.id=any(p_contacts)))
 and not exists(select 1 from public.wrxs_email_suppressions s where s.workspace_id=c.workspace_id and s.email=lower(btrim(t.email)))
 order by t.id limit greatest(0,500-(select count(*)from public.wrxs_campaign_recipients where campaign_id=c.id)) on conflict(campaign_id,email)do nothing;
 get diagnostics n=row_count;return n;
end $$;

create function public.wrxs_campaign_unsubscribe(p_token uuid) returns void language plpgsql security definer set search_path='' as $$
declare r public.wrxs_campaign_recipients%rowtype;
begin
 select * into r from public.wrxs_campaign_recipients where unsubscribe_token=p_token;
 if r.id is null then return;end if;
 insert into public.wrxs_email_suppressions(workspace_id,email,reason)values(r.workspace_id,r.email,'unsubscribed') on conflict do nothing;
 update public.wrxs_campaign_recipients set status='unsubscribed' where workspace_id=r.workspace_id and email=r.email and status not in('bounced','stopped');
end $$;

create function public.wrxs_campaign_recover() returns void language plpgsql security definer set search_path='' as $$
begin
 update public.wrxs_campaign_deliveries set status='unknown',error_code='send_outcome_unknown' where status='submitting' and created_at<now()-interval '5 minutes';
 update public.wrxs_campaign_recipients r set status='needs_review',error_code='send_outcome_unknown' where status='active' and exists(select 1 from public.wrxs_campaign_deliveries d where d.recipient_id=r.id and d.status='unknown');
 update public.wrxs_campaigns c set status='paused',error_code='send_outcome_unknown' where status='running' and exists(select 1 from public.wrxs_campaign_recipients r where r.campaign_id=c.id and r.status='needs_review');
 update public.wrxs_campaigns c set status='completed',updated_at=now() where status='running' and not exists(select 1 from public.wrxs_campaign_recipients r where r.campaign_id=c.id and(r.status in('active','needs_review')or(r.status='auto_reply'and r.step<jsonb_array_length(c.steps))));
end $$;

create function public.wrxs_campaign_claim(p_mailbox uuid,p_lease uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;d public.wrxs_campaign_deliveries%rowtype;cap int;
begin
 if not exists(select 1 from public.wrxs_mailboxes where id=p_mailbox and lease_id=p_lease and lease_until>now() and status='connected') then return null;end if;
 select * into c from public.wrxs_campaigns cc where cc.mailbox_id=p_mailbox and cc.status='running' and cc.start_at<=now()
 and exists(select 1 from public.wrxs_mailboxes m where m.id=cc.mailbox_id and m.user_id=cc.created_by)
 and exists(select 1 from public.workspace_members m where m.workspace_id=cc.workspace_id and m.user_id=cc.created_by and m.role::text in('owner','admin','contributor') and not m.only_shopping and not m.shopping_only)
 and extract(dow from now() at time zone cc.time_zone)::int=any(cc.weekdays)
 and extract(hour from now() at time zone cc.time_zone)>=cc.window_start and extract(hour from now() at time zone cc.time_zone)<cc.window_end
 and exists(select 1 from public.wrxs_campaign_recipients rr where rr.campaign_id=cc.id and rr.status='active' and rr.next_at<=now())
 order by cc.created_at,cc.id for update skip locked limit 1;
 if c.id is null then return null;end if;
 select least(100,min(daily_limit)) into cap from public.wrxs_campaigns where mailbox_id=p_mailbox and status='running';
 if (select count(*)from public.wrxs_campaign_deliveries dd join public.wrxs_campaigns c2 on c2.id=dd.campaign_id where c2.mailbox_id=p_mailbox and dd.status in('submitting','accepted','unknown') and dd.created_at>=date_trunc('day',now() at time zone 'UTC') at time zone 'UTC')>=cap then return null;end if;
 if exists(select 1 from public.wrxs_campaign_deliveries dd join public.wrxs_campaigns c2 on c2.id=dd.campaign_id where c2.mailbox_id=p_mailbox and dd.created_at>now()-make_interval(mins=>c.interval_minutes))then return null;end if;
 select * into r from public.wrxs_campaign_recipients where campaign_id=c.id and status='active' and next_at<=now() order by next_at,id for update skip locked limit 1;
 if r.id is null then return null;end if;
 if exists(select 1 from public.wrxs_email_suppressions where workspace_id=c.workspace_id and email=r.email)then update public.wrxs_campaign_recipients set status='unsubscribed' where id=r.id;return null;end if;
 if not exists(select 1 from public.crm_contacts where id=r.contact_id and workspace_id=c.workspace_id and is_active and lower(btrim(email))=r.email)then update public.wrxs_campaign_recipients set status='stopped',error_code='contact_changed_or_inactive' where id=r.id;return null;end if;
 if exists(select 1 from public.wrxs_campaign_deliveries where recipient_id=r.id and step=r.step)then return null;end if;
 insert into public.wrxs_campaign_deliveries(campaign_id,recipient_id,step,status,message_id)values(c.id,r.id,r.step,'submitting','wrxs-'||gen_random_uuid()::text||'@wrxs.cc')returning * into d;
 return jsonb_build_object('campaign',to_jsonb(c),'recipient',to_jsonb(r),'delivery',to_jsonb(d));
end $$;

create function public.wrxs_campaign_finish(p_delivery uuid,p_status text,p_subject text default null,p_body text default null,p_error text default null) returns void language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;r public.wrxs_campaign_recipients%rowtype;c public.wrxs_campaigns%rowtype;
begin
 select * into d from public.wrxs_campaign_deliveries where id=p_delivery for update;
 if d.id is null or d.status not in('submitting','unknown') or p_status not in('accepted','unknown','failed')then return;end if;
 select * into r from public.wrxs_campaign_recipients where id=d.recipient_id for update;select * into c from public.wrxs_campaigns where id=d.campaign_id;
 update public.wrxs_campaign_deliveries set status=p_status,subject=coalesce(p_subject,subject),body=coalesce(p_body,body),error_code=p_error,accepted_at=case when p_status='accepted' then now() else null end where id=d.id;
 if p_status='accepted' then
  update public.wrxs_campaign_recipients set step=d.step+1,first_sent_at=coalesce(first_sent_at,now()),last_sent_at=now(),error_code=null,
   status=case when status not in('active','needs_review') then status when d.step+1>=jsonb_array_length(c.steps) then 'completed' else 'active' end,
   next_at=now()+make_interval(days=>coalesce((c.steps->(d.step+1)->>'delay_days')::int,0)) where id=r.id;
  if r.contact_id is not null then
   insert into public.crm_interactions(workspace_id,contact_id,created_by,occurred_at,channel,activity_kind,title,note,notes,type,link,next_action)
   values(c.workspace_id,r.contact_id,c.created_by,now(),'email',null,coalesce(p_subject,d.subject),coalesce(p_body,d.body),coalesce(p_body,d.body),'email','wrxs-campaign:'||d.id::text,'none');
  end if;
 else
  update public.wrxs_campaign_recipients set status='needs_review',error_code=coalesce(p_error,'send_outcome_unknown') where id=r.id and status='active';
  update public.wrxs_campaigns set status='paused',error_code=coalesce(p_error,'send_outcome_unknown') where id=c.id and status='running';
 end if;
 if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c.id and status in('active','needs_review','auto_reply'))then update public.wrxs_campaigns set status='completed',updated_at=now() where id=c.id and status in('running','paused');end if;
end $$;

create function public.wrxs_campaign_signal(p_mailbox uuid,p_email text,p_kind text,p_time timestamptz) returns void language plpgsql security definer set search_path='' as $$
declare r record;
begin
 if p_kind not in('replied','bounced','auto_reply')then return;end if;
 for r in select rr.id,rr.workspace_id,rr.email from public.wrxs_campaign_recipients rr join public.wrxs_campaigns c on c.id=rr.campaign_id
 where c.mailbox_id=p_mailbox and rr.email=lower(p_email) and rr.first_sent_at is not null and p_time>=rr.first_sent_at and rr.status in('active','completed','auto_reply')loop
  update public.wrxs_campaign_recipients set status=p_kind where id=r.id;
  if p_kind='bounced' then insert into public.wrxs_email_suppressions(workspace_id,email,reason)values(r.workspace_id,r.email,'bounced') on conflict do nothing;end if;
 end loop;
end $$;
-- Only the server can invoke any campaign RPC or access campaign credentials.
do $$declare f record;begin
 for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'wrxs_campaign_%' loop
 execute format('revoke all on function %s from public,anon,authenticated',f.signature);execute format('grant execute on function %s to service_role',f.signature);
 end loop;
end $$;
commit;
-- Additional service-only worker operations.
begin;
create function public.wrxs_campaign_mailboxes() returns setof public.wrxs_mailboxes language sql security definer set search_path='' as $$
 select m.* from public.wrxs_mailboxes m left join public.wrxs_campaign_sync s on s.mailbox_id=m.id where m.status='connected' and(m.lease_until is null or m.lease_until<now())
 and exists(select 1 from public.wrxs_campaigns c where c.mailbox_id=m.id and(c.status in('running','paused') or(c.status='completed' and c.updated_at>now()-interval '30 days')))
 order by s.last_complete_at nulls first,m.id limit 1;
$$;
create function public.wrxs_campaign_mailbox_removed()returns trigger language plpgsql security definer set search_path='' as $$begin
 update public.wrxs_campaigns set status='paused',error_code='mailbox_disconnected' where mailbox_id=old.id and status='running';return old;end $$;
create trigger wrxs_campaign_disconnect before delete on public.wrxs_mailboxes for each row execute function public.wrxs_campaign_mailbox_removed();
revoke all on function public.wrxs_campaign_mailboxes(),public.wrxs_campaign_mailbox_removed()from public,anon,authenticated;
grant execute on function public.wrxs_campaign_mailboxes()to service_role;
commit;
