begin;
alter table public.wrxs_campaigns add column track_opens boolean not null default true,add column track_clicks boolean not null default true,add column experiment_brief text not null default '';
alter table public.wrxs_campaign_deliveries add column tracking_token uuid not null default gen_random_uuid() unique,add column snapshot jsonb;
create table public.wrxs_campaign_links(id uuid primary key default gen_random_uuid(),delivery_id uuid not null references public.wrxs_campaign_deliveries(id)on delete cascade,target text not null check(length(target)<=4096),unique(delivery_id,target));
create table public.wrxs_campaign_events(id uuid primary key default gen_random_uuid(),delivery_id uuid not null references public.wrxs_campaign_deliveries(id)on delete cascade,link_id uuid references public.wrxs_campaign_links(id)on delete cascade,kind text not null check(kind in('open','click')),automated boolean not null,occurred_at timestamptz not null default now(),bucket bigint not null,dedupe text not null unique);
create index wrxs_engagement_delivery on public.wrxs_campaign_events(delivery_id,kind);
create table public.wrxs_campaign_feedback(id uuid primary key default gen_random_uuid(),mailbox_id uuid not null references public.wrxs_mailboxes(id)on delete cascade,message_id text not null,source_email text not null,campaign_id uuid references public.wrxs_campaigns(id)on delete cascade,recipient_id uuid references public.wrxs_campaign_recipients(id)on delete cascade,delivery_id uuid references public.wrxs_campaign_deliveries(id)on delete cascade,kind text not null check(kind in('replied','auto_reply','bounced')),attribution text not null check(attribution in('thread','address_only','ambiguous')),excerpt text not null default '',intent text not null default 'other',reviewed boolean not null default false,occurred_at timestamptz not null,unique(mailbox_id,message_id,source_email));
create index wrxs_feedback_campaign on public.wrxs_campaign_feedback(campaign_id,kind);
create index wrxs_feedback_recipient on public.wrxs_campaign_feedback(recipient_id,kind);
create index wrxs_feedback_delivery on public.wrxs_campaign_feedback(delivery_id,kind);
create table public.wrxs_campaign_outcomes(recipient_id uuid primary key references public.wrxs_campaign_recipients(id)on delete cascade,outcome text not null check(outcome in('interested','meeting_booked','converted','not_interested','later','none')),note text not null default '',interested_at timestamptz,meeting_at timestamptz,converted_at timestamptz,history jsonb not null default '[]',updated_at timestamptz not null default now());
create table public.wrxs_campaign_lessons(id uuid primary key default gen_random_uuid(),campaign_id uuid not null references public.wrxs_campaigns(id)on delete cascade,created_by uuid not null references auth.users(id),hypothesis text not null,observation text not null,next_test text not null,created_at timestamptz not null default now());
create table public.wrxs_campaign_analyses(id uuid primary key default gen_random_uuid(),workspace_id uuid not null references public.workspaces(id)on delete cascade,created_by uuid not null references auth.users(id),campaign_id uuid references public.wrxs_campaigns(id)on delete cascade,status text not null default 'pending',result jsonb,includes_excerpts boolean not null default false,created_at timestamptz not null default now());
do $$declare t text;begin foreach t in array array['wrxs_campaign_links','wrxs_campaign_events','wrxs_campaign_feedback','wrxs_campaign_outcomes','wrxs_campaign_lessons','wrxs_campaign_analyses']loop execute format('alter table public.%I enable row level security',t);execute format('revoke all on public.%I from public,anon,authenticated',t);execute format('grant all on public.%I to service_role',t);end loop;end $$;

create function public.wrxs_campaign_prepare(p_delivery uuid,p_subject text,p_body text,p_links jsonb)returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;target text;
begin
 select * into d from public.wrxs_campaign_deliveries where id=p_delivery and status='submitting'for update;if d.id is null then raise exception 'Delivery unavailable';end if;
 select * into r from public.wrxs_campaign_recipients where id=d.recipient_id;select * into c from public.wrxs_campaigns where id=d.campaign_id;
 if d.snapshot is null then
  update public.wrxs_campaign_deliveries set subject=p_subject,body=p_body,snapshot=jsonb_build_object('variant',case when c.kind='ab'then r.variant else 0 end,'subject_template',c.steps->d.step->'variants'->(case when c.kind='ab'then r.variant else 0 end)->>'subject','body_template',c.steps->d.step->'variants'->(case when c.kind='ab'then r.variant else 0 end)->>'body','track_opens',c.track_opens,'track_clicks',c.track_clicks,'time_zone',c.time_zone,'experiment',c.experiment_brief,'tags',c.after_send_add_tags,'version',md5((c.steps->d.step)::text))where id=d.id returning * into d;
 end if;
 if jsonb_typeof(p_links)is distinct from 'array'or jsonb_array_length(p_links)>50 then raise exception 'Too many links';end if;
 if(d.snapshot->>'track_clicks')::boolean then
  for target in select distinct value from jsonb_array_elements_text(p_links)loop
   if target ~* '^https?://' and length(target)<=4096 then insert into public.wrxs_campaign_links(delivery_id,target)values(d.id,target)on conflict do nothing;end if;
  end loop;
 end if;
 return jsonb_build_object('token',d.tracking_token,'opens',(d.snapshot->>'track_opens')::boolean,'clicks',(d.snapshot->>'track_clicks')::boolean,'links',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'target',l.target))from public.wrxs_campaign_links l where l.delivery_id=d.id),'[]'::jsonb));
end $$;

create function public.wrxs_campaign_track(p_token uuid,p_kind text,p_automated boolean,p_record boolean default true)returns text language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;l public.wrxs_campaign_links%rowtype;b bigint:=floor(extract(epoch from now())/300);k text;
begin
 if p_kind='click'then select * into l from public.wrxs_campaign_links where id=p_token;select * into d from public.wrxs_campaign_deliveries where id=l.delivery_id;
 elsif p_kind='open'then select * into d from public.wrxs_campaign_deliveries where tracking_token=p_token;
 else return null;end if;
 if d.id is null then return null;end if;
 if p_record and d.status in('accepted','submitting','unknown')and coalesce((d.snapshot->>case when p_kind='open'then 'track_opens'else 'track_clicks'end)::boolean,false)then
  k:=d.id::text||':'||p_kind||':'||coalesce(l.id::text,'')||':'||b::text||':'||coalesce(p_automated,false)::text;
  insert into public.wrxs_campaign_events(delivery_id,link_id,kind,automated,bucket,dedupe)values(d.id,l.id,p_kind,coalesce(p_automated,false),b,k)on conflict do nothing;
 end if;
 return l.target;
end $$;

-- Keep safety stopping separate from performance credit: an ambiguous reply
-- stops follow-ups to the address but is not credited to every campaign.
create function public.wrxs_campaign_feedback(p_mailbox uuid,p_message text,p_email text,p_kind text,p_time timestamptz,p_refs text[],p_excerpt text,p_intent text)returns void language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;r public.wrxs_campaign_recipients%rowtype;campaign_count int;how text:='thread';
begin
 if p_kind not in('replied','auto_reply','bounced')or length(p_message)>1000 or p_time>now()+interval '1 day'then return;end if;
 if exists(select 1 from public.wrxs_campaign_feedback where mailbox_id=p_mailbox and message_id=p_message and source_email=lower(btrim(p_email)))then return;end if;
 select dd.* into d from public.wrxs_campaign_deliveries dd join public.wrxs_campaign_recipients rr on rr.id=dd.recipient_id join public.wrxs_campaigns c on c.id=dd.campaign_id where c.mailbox_id=p_mailbox and rr.email=lower(btrim(p_email))and dd.status='accepted'and dd.accepted_at<=p_time and lower(dd.message_id)=any(p_refs)order by dd.accepted_at desc limit 1;
 if d.id is null then
  how:='address_only';
  select count(distinct rr.campaign_id)into campaign_count from public.wrxs_campaign_recipients rr join public.wrxs_campaigns c on c.id=rr.campaign_id where c.mailbox_id=p_mailbox and rr.email=lower(btrim(p_email))and rr.first_sent_at<=p_time;
  if campaign_count=1 then select dd.* into d from public.wrxs_campaign_deliveries dd join public.wrxs_campaign_recipients rr on rr.id=dd.recipient_id join public.wrxs_campaigns c on c.id=dd.campaign_id where c.mailbox_id=p_mailbox and rr.email=lower(btrim(p_email))and dd.status='accepted'and dd.accepted_at<=p_time order by dd.accepted_at desc limit 1;
  else how:='ambiguous';end if;
 end if;
 if d.id is not null then select * into r from public.wrxs_campaign_recipients where id=d.recipient_id;end if;
 -- Only ingest mail from an address with a real campaign send.
 if d.id is null and not exists(select 1 from public.wrxs_campaign_recipients rr join public.wrxs_campaigns c on c.id=rr.campaign_id where c.mailbox_id=p_mailbox and rr.email=lower(btrim(p_email))and rr.first_sent_at<=p_time)then return;end if;
 insert into public.wrxs_campaign_feedback(mailbox_id,message_id,source_email,campaign_id,recipient_id,delivery_id,kind,attribution,excerpt,intent,occurred_at)values(p_mailbox,p_message,lower(btrim(p_email)),d.campaign_id,r.id,d.id,p_kind,how,left(coalesce(p_excerpt,''),4000),case when p_kind='auto_reply'then 'auto_reply'when p_intent in('interested','question','not_interested','wrong_person','timing','unsubscribe','other')then p_intent else 'other'end,p_time)on conflict do nothing;
 perform public.wrxs_campaign_signal(p_mailbox,lower(btrim(p_email)),p_kind,p_time);
end $$;

create function public.wrxs_campaign_analysis_claim(p_workspace uuid,p_user uuid,p_campaign uuid,p_excerpts boolean)returns uuid language plpgsql security definer set search_path='' as $$
declare result uuid;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,0));
 if exists(select 1 from public.wrxs_campaign_analyses where created_by=p_user and created_at>now()-interval '1 minute')or(select count(*)from public.wrxs_campaign_analyses where created_by=p_user and created_at>now()-interval '1 day')>=10 then return null;end if;
 insert into public.wrxs_campaign_analyses(workspace_id,created_by,campaign_id,includes_excerpts)values(p_workspace,p_user,p_campaign,p_excerpts)returning id into result;return result;
end $$;

create function public.wrxs_campaign_outcome(p_recipient uuid,p_outcome text,p_note text)returns void language plpgsql security definer set search_path='' as $$
begin
 if p_outcome not in('none','interested','meeting_booked','converted','not_interested','later')then raise exception 'Invalid outcome';end if;
 insert into public.wrxs_campaign_outcomes(recipient_id,outcome,note,interested_at,meeting_at,converted_at,history)
 values(p_recipient,p_outcome,left(p_note,2000),case when p_outcome in('interested','meeting_booked','converted')then now()end,case when p_outcome='meeting_booked'then now()end,case when p_outcome='converted'then now()end,jsonb_build_array(jsonb_build_object('outcome',p_outcome,'at',now(),'note',left(p_note,2000))))
 on conflict(recipient_id)do update set outcome=excluded.outcome,note=excluded.note,updated_at=now(),
 interested_at=case when p_outcome='none'then null else coalesce(public.wrxs_campaign_outcomes.interested_at,excluded.interested_at)end,
 meeting_at=case when p_outcome='none'then null else coalesce(public.wrxs_campaign_outcomes.meeting_at,excluded.meeting_at)end,
 converted_at=case when p_outcome='none'then null else coalesce(public.wrxs_campaign_outcomes.converted_at,excluded.converted_at)end,
 history=public.wrxs_campaign_outcomes.history||excluded.history;
end $$;
revoke all on function public.wrxs_campaign_outcome(uuid,text,text)from public,anon,authenticated;
grant execute on function public.wrxs_campaign_outcome(uuid,text,text)to service_role;

create view public.wrxs_campaign_recipient_metrics as
select r.*,c.created_by,c.created_at as campaign_created,c.kind,
 exists(select 1 from public.wrxs_campaign_deliveries d where d.recipient_id=r.id and d.status='accepted'and(d.snapshot->>'track_opens')::boolean)as opens_covered,
 exists(select 1 from public.wrxs_campaign_deliveries d where d.recipient_id=r.id and d.status='accepted'and(d.snapshot->>'track_clicks')::boolean)as clicks_covered,
 exists(select 1 from public.wrxs_campaign_events e join public.wrxs_campaign_deliveries d on d.id=e.delivery_id where d.recipient_id=r.id and d.status='accepted'and e.kind='open'and not e.automated)as opened,
 exists(select 1 from public.wrxs_campaign_events e join public.wrxs_campaign_deliveries d on d.id=e.delivery_id where d.recipient_id=r.id and d.status='accepted'and e.kind='click'and not e.automated)as clicked,
 exists(select 1 from public.wrxs_campaign_feedback f where f.recipient_id=r.id and f.kind='replied')as replied,
 exists(select 1 from public.wrxs_campaign_feedback f where f.recipient_id=r.id and f.kind='auto_reply')as automatic_reply,
 (r.status='bounced'or exists(select 1 from public.wrxs_campaign_feedback f where f.recipient_id=r.id and f.kind='bounced'))as bounced,
 coalesce(o.outcome,'none')as outcome,o.interested_at,o.meeting_at,o.converted_at
from public.wrxs_campaign_recipients r join public.wrxs_campaigns c on c.id=r.campaign_id left join public.wrxs_campaign_outcomes o on o.recipient_id=r.id;
revoke all on public.wrxs_campaign_recipient_metrics from public,anon,authenticated;grant select on public.wrxs_campaign_recipient_metrics to service_role;

create function public.wrxs_campaign_analytics(p_workspace uuid,p_user uuid,p_campaign uuid default null,p_since timestamptz default null)returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
 if not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=p_user and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only)then raise exception 'Campaign access required';end if;
 with scoped as(select * from public.wrxs_campaigns where workspace_id=p_workspace and created_by=p_user and deleted_at is null and(p_campaign is null or id=p_campaign)and(p_since is null or created_at>=p_since)),
 stats as(select m.campaign_id,case when grouping(m.variant)=1 then -1 else m.variant end as variant,count(*)as recipients,count(*)filter(where first_sent_at is not null)as sent,count(*)filter(where opens_covered)as opens_covered,count(*)filter(where clicks_covered)as clicks_covered,count(*)filter(where opened)as opened,count(*)filter(where clicked)as clicked,count(*)filter(where replied)as replied,count(*)filter(where automatic_reply)as auto_replies,count(*)filter(where bounced)as bounced,count(*)filter(where m.status='unsubscribed')as unsubscribed,count(*)filter(where m.status='needs_review')as needs_review,count(*)filter(where m.status='replied'and not replied)as unattributed_reply_signals,count(*)filter(where first_sent_at is not null and(outcome in('interested','meeting_booked','converted')or interested_at is not null))as interested,count(*)filter(where first_sent_at is not null and(outcome='meeting_booked'or meeting_at is not null))as meetings,count(*)filter(where first_sent_at is not null and(outcome='converted'or converted_at is not null))as converted from public.wrxs_campaign_recipient_metrics m join scoped c on c.id=m.campaign_id group by grouping sets((m.campaign_id,m.variant),(m.campaign_id))),
 deliveries as(select d.* from public.wrxs_campaign_deliveries d join scoped c on c.id=d.campaign_id),
 events as(select e.*,d.campaign_id,d.recipient_id from public.wrxs_campaign_events e join deliveries d on d.id=e.delivery_id where d.status='accepted'),
 feedback as(select f.* from public.wrxs_campaign_feedback f join scoped c on c.id=f.campaign_id),
 cohorts as(select d.campaign_id,d.step,coalesce((d.snapshot->>'variant')::int,r.variant)as variant,d.snapshot->>'version'as version,d.snapshot->>'subject_template'as subject_template,d.snapshot->>'body_template'as body_template,count(*)as sent,count(*)filter(where exists(select 1 from events e where e.delivery_id=d.id and e.kind='open'and not e.automated))as opened,count(*)filter(where exists(select 1 from events e where e.delivery_id=d.id and e.kind='click'and not e.automated))as clicked,count(*)filter(where exists(select 1 from feedback f where f.delivery_id=d.id and f.kind='replied'))as replied,min(d.accepted_at)as first_sent,max(d.accepted_at)as last_sent from deliveries d join public.wrxs_campaign_recipients r on r.id=d.recipient_id where d.status='accepted'group by d.campaign_id,d.step,coalesce((d.snapshot->>'variant')::int,r.variant),d.snapshot->>'version',d.snapshot->>'subject_template',d.snapshot->>'body_template'),
 day_events as(select(accepted_at at time zone 'UTC')::date as day,'sent'::text as kind,count(*)as n from deliveries where status='accepted'and accepted_at>=now()-interval '90 days'group by 1 union all select(occurred_at at time zone 'UTC')::date,kind,count(*)from events where not automated and occurred_at>=now()-interval '90 days'group by 1,2 union all select(occurred_at at time zone 'UTC')::date,'reply',count(*)from feedback where kind='replied'and occurred_at>=now()-interval '90 days'group by 1),
 days as(select day,sum(n)filter(where kind='sent')as sent,sum(n)filter(where kind='open')as opens,sum(n)filter(where kind='click')as clicks,sum(n)filter(where kind='reply')as replies from day_events group by day),
 timings as(select extract(isodow from d.accepted_at at time zone coalesce(d.snapshot->>'time_zone',c.time_zone))::int as weekday,extract(hour from d.accepted_at at time zone coalesce(d.snapshot->>'time_zone',c.time_zone))::int as hour,count(*)as sent,count(*)filter(where exists(select 1 from feedback f where f.delivery_id=d.id and f.kind='replied'))as replied from deliveries d join scoped c on c.id=d.campaign_id where d.status='accepted'group by 1,2),
 links as(select l.target,count(distinct e.recipient_id)filter(where not e.automated)as recipients,count(e.id)filter(where not e.automated)as clicks,count(e.id)filter(where e.automated)as automated from public.wrxs_campaign_links l join events e on e.link_id=l.id group by l.target)
 select jsonb_build_object(
 'campaigns',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'kind',c.kind,'status',c.status,'archived_at',c.archived_at,'created_at',c.created_at,'experiment_brief',c.experiment_brief,'steps',case when p_campaign is not null then c.steps else null end,'metrics',coalesce((select to_jsonb(s)-'campaign_id'-'variant'from stats s where s.campaign_id=c.id and s.variant=-1),'{}'::jsonb),'variants',coalesce((select jsonb_agg(to_jsonb(s)-'campaign_id'order by s.variant)from stats s where s.campaign_id=c.id and s.variant<>-1),'[]'::jsonb),'accepted_messages',(select count(*)from deliveries d where d.campaign_id=c.id and d.status='accepted'),'failed_messages',(select count(*)from deliveries d where d.campaign_id=c.id and d.status='failed'),'unknown_messages',(select count(*)from deliveries d where d.campaign_id=c.id and d.status='unknown'))order by c.created_at desc)from scoped c),'[]'::jsonb),
 'cohorts',coalesce((select jsonb_agg(to_jsonb(t))from(select * from cohorts order by last_sent desc limit 200)t),'[]'::jsonb),
 'cohorts_total',(select count(*)from cohorts),
 'daily',coalesce((select jsonb_agg(to_jsonb(t)order by day)from days t),'[]'::jsonb),
 'timing',coalesce((select jsonb_agg(to_jsonb(t))from timings t),'[]'::jsonb),
 'links',coalesce((select jsonb_agg(to_jsonb(t))from(select * from links order by clicks desc limit 30)t),'[]'::jsonb),
 'feedback',coalesce((select jsonb_agg(to_jsonb(t))from(select id,campaign_id,recipient_id,delivery_id,kind,attribution,excerpt,intent,reviewed,occurred_at from feedback order by occurred_at desc limit 100)t),'[]'::jsonb),
 'feedback_total',(select count(*)from feedback),
 'ambiguous_replies',(select count(*)from public.wrxs_campaign_feedback f join public.wrxs_mailboxes m on m.id=f.mailbox_id where m.user_id=p_user and f.attribution='ambiguous'and exists(select 1 from scoped c where c.mailbox_id=m.id)),
 'intent_totals',coalesce((select jsonb_agg(to_jsonb(t))from(select intent,reviewed,count(*)as n from feedback where kind='replied'group by intent,reviewed)t),'[]'::jsonb),
 'contacts',case when p_campaign is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'email',r.email,'contact_id',r.contact_id,'sent',r.first_sent_at,'outcome',coalesce(o.outcome,'none'),'note',coalesce(o.note,'')))from public.wrxs_campaign_recipients r join scoped c on c.id=r.campaign_id left join public.wrxs_campaign_outcomes o on o.recipient_id=r.id),'[]'::jsonb)end,
 'lessons',coalesce((select jsonb_agg(to_jsonb(t))from(select l.* from public.wrxs_campaign_lessons l join scoped c on c.id=l.campaign_id order by l.created_at desc limit 100)t),'[]'::jsonb),
 'analyses',coalesce((select jsonb_agg(to_jsonb(t))from(select a.* from public.wrxs_campaign_analyses a where a.workspace_id=p_workspace and a.created_by=p_user and(p_campaign is null or a.campaign_id=p_campaign)order by a.created_at desc limit 10)t),'[]'::jsonb),
 'quality',jsonb_build_object('median_reply_hours',(select percentile_cont(0.5)within group(order by extract(epoch from(f.occurred_at-d.accepted_at))/3600)from feedback f join deliveries d on d.id=f.delivery_id where f.kind='replied'),'thread_replies',(select count(*)from feedback where kind='replied'and attribution='thread'),'address_replies',(select count(*)from feedback where kind='replied'and attribution='address_only'),'automated_requests',(select count(*)from events where automated),'raw_open_requests',(select count(*)from events where kind='open'),'raw_click_requests',(select count(*)from events where kind='click'),'tracking_started_at',(select min(accepted_at)from deliveries where snapshot is not null),'last_mailbox_sync',(select max(s.last_complete_at)from public.wrxs_campaign_sync s where exists(select 1 from scoped c where c.mailbox_id=s.mailbox_id))))into result;
 return result;
end $$;

do $$declare f text;begin foreach f in array array['wrxs_campaign_prepare(uuid,text,text,jsonb)','wrxs_campaign_track(uuid,text,boolean,boolean)','wrxs_campaign_feedback(uuid,text,text,text,timestamptz,text[],text,text)','wrxs_campaign_analysis_claim(uuid,uuid,uuid,boolean)','wrxs_campaign_analytics(uuid,uuid,uuid,timestamptz)']loop execute 'revoke all on function public.'||f||' from public,anon,authenticated';execute 'grant execute on function public.'||f||' to service_role';end loop;end $$;
create or replace function public.wrxs_campaign_save(p_id uuid,p_workspace uuid,p_user uuid,p_values jsonb)returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;v public.wrxs_campaigns%rowtype;i int;
begin
 select * into c from public.wrxs_campaigns where id=p_id and workspace_id=p_workspace and created_by=p_user and deleted_at is null and archived_at is null for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=p_user and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only)then raise exception 'Campaign access required';end if;
 if c.status not in('draft','paused')then return jsonb_build_object('error','pause_before_editing');end if;
 if exists(select 1 from public.wrxs_campaign_deliveries where campaign_id=c.id and status in('submitting','unknown'))then return jsonb_build_object('error','pending_campaign_send');end if;
 v:=jsonb_populate_record(c,p_values);
 if c.status='paused' then
  if v.kind<>c.kind or v.mailbox_id is distinct from c.mailbox_id or jsonb_array_length(v.steps)<>jsonb_array_length(c.steps)then return jsonb_build_object('error','campaign_structure_locked');end if;
  for i in 0..jsonb_array_length(c.steps)-1 loop
   if jsonb_array_length(v.steps->i->'variants')<>jsonb_array_length(c.steps->i->'variants')then return jsonb_build_object('error','campaign_structure_locked');end if;
  end loop;
  -- These sends were definitively rejected by Microsoft. Drop the unsent
  -- rate-limit attempt so a retry reserves the current marker settings.
  delete from public.wrxs_campaign_deliveries where campaign_id=c.id and status='failed'and error_code='microsoft_rate_limited';
 end if;
 update public.wrxs_campaigns set name=v.name,kind=v.kind,mailbox_id=v.mailbox_id,steps=v.steps,sender_details=v.sender_details,
 start_at=v.start_at,time_zone=v.time_zone,window_start=v.window_start,window_end=v.window_end,weekdays=v.weekdays,daily_limit=v.daily_limit,interval_minutes=v.interval_minutes,track_opens=v.track_opens,track_clicks=v.track_clicks,experiment_brief=v.experiment_brief,
 after_send_add_tags=v.after_send_add_tags,after_send_remove_tags=v.after_send_remove_tags,exclude_tag_ids=v.exclude_tag_ids,
 error_code=case when error_code='tag_deleted_review_settings'then null else error_code end,updated_at=now()where id=c.id returning * into c;
 if c.status='paused' then
  update public.wrxs_campaign_recipients set next_at=greatest(now(),c.start_at,case when step=0 then now()else last_sent_at+make_interval(days=>coalesce((c.steps->step->>'delay_days')::int,0))end)where campaign_id=c.id and status='active';
 end if;
 return jsonb_build_object('campaign',to_jsonb(c));
end $$;

create function public.wrxs_campaign_feedback_batch(p_mailbox uuid,p_signals jsonb)returns void language plpgsql security definer set search_path='' as $$
declare s jsonb;begin
 if jsonb_typeof(p_signals)is distinct from 'array'or jsonb_array_length(p_signals)>1000 then raise exception 'Invalid feedback batch';end if;
 for s in select value from jsonb_array_elements(p_signals)loop
  perform public.wrxs_campaign_feedback(p_mailbox,s->>'message',s->>'email',s->>'kind',(s->>'time')::timestamptz,array(select jsonb_array_elements_text(coalesce(s->'refs','[]'::jsonb))),s->>'excerpt',s->>'intent');
 end loop;
end $$;
revoke all on function public.wrxs_campaign_feedback_batch(uuid,jsonb)from public,anon,authenticated;
grant execute on function public.wrxs_campaign_feedback_batch(uuid,jsonb)to service_role;
commit;
