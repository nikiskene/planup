begin;
alter table public.wrxs_campaigns add column pipeline_stages jsonb,add column initial_stage_id uuid;
alter table public.wrxs_campaign_recipients add column pipeline_stage_id uuid,add column stage_entered_at timestamptz,add column pipeline_last_delivery_id uuid;
alter table public.wrxs_campaign_recipients drop constraint wrxs_campaign_recipients_status_check;
alter table public.wrxs_campaign_recipients add constraint wrxs_campaign_recipients_status_check check(status in('active','parked','completed','replied','bounced','unsubscribed','stopped','auto_reply','needs_review'));
alter table public.wrxs_campaign_deliveries add column rule_id uuid;
create unique index wrxs_delivery_rule_once on public.wrxs_campaign_deliveries(recipient_id,rule_id)where rule_id is not null;
create table public.wrxs_campaign_stage_events(id uuid primary key default gen_random_uuid(),campaign_id uuid not null references public.wrxs_campaigns(id)on delete cascade,recipient_id uuid not null references public.wrxs_campaign_recipients(id)on delete cascade,from_stage uuid,to_stage uuid not null,reason text not null,actor uuid,created_at timestamptz not null default now());
alter table public.wrxs_campaign_stage_events enable row level security;
revoke all on public.wrxs_campaign_stage_events from public,anon,authenticated;
grant all on public.wrxs_campaign_stage_events to service_role;
create index wrxs_stage_event_campaign on public.wrxs_campaign_stage_events(campaign_id,created_at desc);

create function public.wrxs_validate_pipeline()returns trigger language plpgsql security definer set search_path='' as $$
declare s jsonb;e jsonb;ids uuid[];rule_ids uuid[];starts uuid[];used uuid[]:='{}';stage_id uuid;
begin
 if new.pipeline_stages is null then
  if tg_op='UPDATE'and old.pipeline_stages is not null then raise exception 'A configured pipeline cannot be disabled';end if;
  return new;
 end if;
 if jsonb_typeof(new.pipeline_stages)<>'array'or jsonb_array_length(new.pipeline_stages)not between 1 and 20 then raise exception 'Use 1 to 20 pipeline stages';end if;
 for s in select value from jsonb_array_elements(new.pipeline_stages)loop
  stage_id:=(s->>'id')::uuid;
  if stage_id is null or length(btrim(coalesce(s->>'name','')))not between 1 and 80 then raise exception 'Give every stage a name and ID';end if;
  if coalesce((s->>'automatic')::boolean,false)and coalesce((s->>'terminal')::boolean,false)then raise exception 'A final stage cannot send automatically';end if;
  ids:=array_append(ids,stage_id);
 end loop;
 if cardinality(ids)<>(select count(distinct value)from unnest(ids)value)or new.initial_stage_id is null or not(new.initial_stage_id=any(ids))then raise exception 'Choose a valid initial stage and unique stage IDs';end if;
 for s in select value from jsonb_array_elements(new.pipeline_stages)loop
  if nullif(s->>'reply_stage_id','')is not null and not((s->>'reply_stage_id')::uuid=any(ids))then raise exception 'Reply destination is missing';end if;
  if nullif(s->>'no_reply_stage_id','')is not null then
   if not((s->>'no_reply_stage_id')::uuid=any(ids))or coalesce((s->>'no_reply_days')::int,0)not between 1 and 90 or s->>'no_reply_stage_id'=s->>'id'then raise exception 'Choose a different no-reply destination and 1 to 90 days';end if;
  end if;
 end loop;
 for e in select value from jsonb_array_elements(new.steps)loop
  rule_ids:=array_append(rule_ids,(e->>'id')::uuid);
  if jsonb_typeof(e->'start_stage_ids')is distinct from 'array'then raise exception 'Choose start stages for every email';end if;
  starts:=array(select jsonb_array_elements_text(e->'start_stage_ids')::uuid);
  if nullif(e->>'sent_stage_id','')is null or cardinality(starts)=0 or not(starts<@ids)or starts&&used or not((e->>'sent_stage_id')::uuid=any(ids))or(e->>'sent_stage_id')::uuid=any(starts)then raise exception 'Use unique email start stages and a different after-send destination';end if;
  used:=used||starts;
 end loop;
 if array_position(rule_ids,null)is not null or cardinality(rule_ids)<>(select count(distinct value)from unnest(rule_ids)value)then raise exception 'Use stable unique IDs for each email';end if;
 if exists(select 1 from public.wrxs_campaign_recipients where campaign_id=new.id and pipeline_stage_id is not null and not(pipeline_stage_id=any(ids)))then raise exception 'Move leads out of a stage before deleting it';end if;
 return new;
end $$;
create trigger wrxs_validate_pipeline before insert or update of pipeline_stages,initial_stage_id,steps on public.wrxs_campaigns for each row execute function public.wrxs_validate_pipeline();

create function public.wrxs_pipeline_queue(p_campaign uuid,p_recipient uuid,p_force boolean default false)returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;s jsonb;e jsonb;idx int;d public.wrxs_campaign_deliveries%rowtype;
begin
 select * into c from public.wrxs_campaigns where id=p_campaign for update;
 select * into r from public.wrxs_campaign_recipients where id=p_recipient and campaign_id=c.id for update;
 if c.pipeline_stages is null or r.id is null or r.status in('stopped','unsubscribed','bounced','auto_reply','needs_review')then return;end if;
 if r.pipeline_stage_id is null then
  update public.wrxs_campaign_recipients set pipeline_stage_id=c.initial_stage_id,stage_entered_at=now()where id=r.id returning * into r;
  insert into public.wrxs_campaign_stage_events(campaign_id,recipient_id,to_stage,reason)values(c.id,r.id,c.initial_stage_id,'enrolled');
 end if;
 select value into s from jsonb_array_elements(c.pipeline_stages)where value->>'id'=r.pipeline_stage_id::text;
 if coalesce((s->>'terminal')::boolean,false)then update public.wrxs_campaign_recipients set status='completed',error_code=null where id=r.id;return;end if;
 if not coalesce((s->>'automatic')::boolean,false)and not p_force then update public.wrxs_campaign_recipients set status='parked',error_code=null where id=r.id;return;end if;
 select value,(ordinality-1)::int into e,idx from jsonb_array_elements(c.steps)with ordinality where value->'start_stage_ids'?r.pipeline_stage_id::text limit 1;
 if e is null then update public.wrxs_campaign_recipients set status='parked',error_code='no_email_for_stage'where id=r.id;return;end if;
 select * into d from public.wrxs_campaign_deliveries where recipient_id=r.id and(rule_id=(e->>'id')::uuid or step=idx)limit 1;
 if d.status='accepted'then update public.wrxs_campaign_recipients set status='parked',error_code='email_already_sent'where id=r.id;return;end if;
 if d.status in('unknown','submitting')or(d.status='failed'and d.error_code<>'microsoft_rate_limited')then update public.wrxs_campaign_recipients set status='needs_review',error_code='send_requires_review'where id=r.id;return;end if;
 update public.wrxs_campaign_recipients set step=idx,status='active',error_code=null,next_at=greatest(c.start_at,coalesce(r.stage_entered_at,now())+make_interval(days=>coalesce((e->>'delay_days')::int,0)),case when d.status='failed'then r.next_at else '-infinity'::timestamptz end)where id=r.id;
end $$;

create function public.wrxs_pipeline_transition(p_campaign uuid,p_recipient uuid,p_stage uuid,p_reason text,p_actor uuid default null)returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;
begin
 select * into c from public.wrxs_campaigns where id=p_campaign for update;
 select * into r from public.wrxs_campaign_recipients where id=p_recipient and campaign_id=c.id for update;
 if not exists(select 1 from jsonb_array_elements(c.pipeline_stages)s where s->>'id'=p_stage::text)then raise exception 'Stage not in this campaign';end if;
 if r.pipeline_stage_id=p_stage then return;end if;
 if exists(select 1 from public.wrxs_campaign_deliveries where recipient_id=r.id and status in('submitting','unknown'))then raise exception 'Resolve pending or uncertain sends before moving this lead';end if;
 update public.wrxs_campaign_recipients set pipeline_stage_id=p_stage,stage_entered_at=now(),status=case when status in('unsubscribed','bounced','needs_review')then status else 'parked'end,error_code=null where id=r.id;
 insert into public.wrxs_campaign_stage_events(campaign_id,recipient_id,from_stage,to_stage,reason,actor)values(c.id,r.id,r.pipeline_stage_id,p_stage,p_reason,p_actor);
 perform public.wrxs_pipeline_queue(c.id,r.id,false);
end $$;

create function public.wrxs_campaign_move(p_campaign uuid,p_user uuid,p_recipient uuid,p_expected uuid,p_stage uuid,p_send boolean default false)returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;
begin
 select * into c from public.wrxs_campaigns where id=p_campaign and created_by=p_user and archived_at is null and deleted_at is null and status in('draft','running','paused','completed')for update;
 if c.id is null or c.pipeline_stages is null or not exists(select 1 from public.workspace_members where workspace_id=c.workspace_id and user_id=p_user and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only)then raise exception 'Campaign access required';end if;
 select * into r from public.wrxs_campaign_recipients where id=p_recipient and campaign_id=c.id for update;
 if r.id is null or r.pipeline_stage_id is distinct from p_expected then raise exception 'This lead has moved. Refresh the board';end if;
 if r.status='needs_review'or exists(select 1 from public.wrxs_campaign_deliveries where recipient_id=r.id and status in('submitting','unknown'))then raise exception 'Resolve pending or uncertain sends before moving this lead';end if;
 if c.status='completed'then update public.wrxs_campaigns set status='paused'where id=c.id;end if;
 if p_send then
  if r.pipeline_stage_id is distinct from p_stage then raise exception 'Move the lead before queuing an email';end if;
  if r.status in('unsubscribed','bounced','stopped','auto_reply')or exists(select 1 from public.wrxs_email_suppressions where workspace_id=c.workspace_id and email=r.email)then raise exception 'This address is stopped or suppressed';end if;
  perform public.wrxs_pipeline_queue(c.id,r.id,true);
 else perform public.wrxs_pipeline_transition(c.id,r.id,p_stage,'manual',p_user);end if;
end $$;

create function public.wrxs_pipeline_tick(p_mailbox uuid)returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;s jsonb;
begin
 for c in select * from public.wrxs_campaigns where mailbox_id=p_mailbox and status='running'and pipeline_stages is not null and archived_at is null and deleted_at is null order by id for update skip locked loop
  for r in select * from public.wrxs_campaign_recipients where campaign_id=c.id and status in('active','parked')order by id for update skip locked loop
   if r.pipeline_stage_id is null then perform public.wrxs_pipeline_queue(c.id,r.id,false);continue;end if;
   select value into s from jsonb_array_elements(c.pipeline_stages)where value->>'id'=r.pipeline_stage_id::text;
   if nullif(s->>'no_reply_stage_id','')is not null and r.stage_entered_at+make_interval(days=>(s->>'no_reply_days')::int)<=now()
    and not exists(select 1 from public.wrxs_campaign_feedback where recipient_id=r.id and kind='replied'and occurred_at>=r.stage_entered_at)
    and not exists(select 1 from public.wrxs_campaign_deliveries where recipient_id=r.id and status in('submitting','unknown'))then
    perform public.wrxs_pipeline_transition(c.id,r.id,(s->>'no_reply_stage_id')::uuid,'no_reply_timer',null);
   end if;
  end loop;
 end loop;
end $$;

create function public.wrxs_pipeline_reply(p_feedback uuid,p_reviewed boolean default false)returns void language plpgsql security definer set search_path='' as $$
declare f public.wrxs_campaign_feedback%rowtype;c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;s jsonb;
begin
 select * into f from public.wrxs_campaign_feedback where id=p_feedback and kind='replied';
 select * into c from public.wrxs_campaigns where id=f.campaign_id and pipeline_stages is not null and archived_at is null and deleted_at is null and status in('running','paused')for update;
 if c.id is null then return;end if;
 select * into r from public.wrxs_campaign_recipients where id=f.recipient_id for update;
 if r.status in('unsubscribed','bounced','stopped','needs_review','auto_reply')or r.pipeline_last_delivery_id is distinct from f.delivery_id or f.occurred_at<r.stage_entered_at then return;end if;
 select value into s from jsonb_array_elements(c.pipeline_stages)where value->>'id'=r.pipeline_stage_id::text;
 if nullif(s->>'reply_stage_id','')is null then return;end if;
 if f.intent in('unsubscribe','not_interested','wrong_person')then return;end if;
 if coalesce(s->>'reply_policy','reviewed')='reviewed'and not(p_reviewed and f.reviewed and f.intent='interested')then return;end if;
 perform public.wrxs_pipeline_transition(c.id,r.id,(s->>'reply_stage_id')::uuid,'reply',null);
end $$;
create or replace function public.wrxs_campaign_claim(p_mailbox uuid,p_lease uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;d public.wrxs_campaign_deliveries%rowtype;cap int;marker uuid;
begin
 if not exists(select 1 from public.wrxs_mailboxes where id=p_mailbox and lease_id=p_lease and lease_until>now() and status='connected') then return null;end if;
 perform public.wrxs_pipeline_tick(p_mailbox);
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
 if r.first_sent_at is null and (
 exists(select 1 from public.crm_contacts twin join public.crm_contact_tags ct on ct.contact_id=twin.id and ct.workspace_id=twin.workspace_id where twin.workspace_id=c.workspace_id and lower(btrim(twin.email))=r.email and ct.tag_id=any(c.after_send_add_tags||c.exclude_tag_ids))
 or exists(select 1 from public.wrxs_campaign_tag_receipts h where h.workspace_id=c.workspace_id and h.email=r.email and h.tag_id=any(c.after_send_add_tags||c.exclude_tag_ids) and h.sent_at is not null)
 )then update public.wrxs_campaign_recipients set status='stopped',error_code='already_tagged_or_sent'where id=r.id;return null;end if;
 select * into d from public.wrxs_campaign_deliveries where recipient_id=r.id and step=r.step for update;
 if d.id is not null then
  if d.status='failed' and d.error_code='microsoft_rate_limited' and d.attempts<5 then
   update public.wrxs_campaign_deliveries set status='submitting',created_at=now(),attempts=attempts+1,error_code=null where id=d.id returning * into d;
   return jsonb_build_object('campaign',to_jsonb(c),'recipient',to_jsonb(r),'delivery',to_jsonb(d));
  end if;
  return null;
 end if;
 insert into public.wrxs_campaign_deliveries(campaign_id,recipient_id,step,rule_id,status,message_id)values(c.id,r.id,r.step,case when c.pipeline_stages is not null then(c.steps->r.step->>'id')::uuid end,'submitting','wrxs-'||gen_random_uuid()::text||'@wrxs.cc')returning * into d;
 if r.first_sent_at is null then
  -- Sorted marker acquisition prevents deadlocks when campaigns share tags.
  foreach marker in array array(select distinct id from unnest(c.after_send_add_tags)t(id) order by id) loop
   insert into public.wrxs_campaign_tag_receipts(workspace_id,email,tag_id,delivery_id)values(c.workspace_id,r.email,marker,d.id)on conflict do nothing;
   if not exists(select 1 from public.wrxs_campaign_tag_receipts where workspace_id=c.workspace_id and email=r.email and tag_id=marker and delivery_id=d.id)then
    -- Deleting our unsent delivery releases only our partial reservations.
    delete from public.wrxs_campaign_deliveries where id=d.id;
    update public.wrxs_campaign_recipients set next_at=now()+interval '5 minutes',error_code='waiting_for_other_campaign'where id=r.id;
    return null;
   end if;
  end loop;
 end if;
 return jsonb_build_object('campaign',to_jsonb(c),'recipient',to_jsonb(r),'delivery',to_jsonb(d));
end $$;
create or replace function public.wrxs_campaign_finish(p_delivery uuid,p_status text,p_subject text default null,p_body text default null,p_error text default null) returns void language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;r public.wrxs_campaign_recipients%rowtype;c public.wrxs_campaigns%rowtype;
begin
 select * into d from public.wrxs_campaign_deliveries where id=p_delivery;
 if d.id is null then return;end if;
 select * into c from public.wrxs_campaigns where id=d.campaign_id for update;
 select * into r from public.wrxs_campaign_recipients where id=d.recipient_id for update;
 select * into d from public.wrxs_campaign_deliveries where id=p_delivery for update;
 if d.status not in('submitting','unknown')or p_status not in('accepted','unknown','failed')then return;end if;
 update public.wrxs_campaign_deliveries set status=p_status,subject=coalesce(p_subject,subject),body=coalesce(p_body,body),error_code=p_error,accepted_at=case when p_status='accepted' then now() else null end where id=d.id;
 if p_status='accepted' then
  update public.wrxs_campaign_recipients set step=d.step+1,first_sent_at=coalesce(first_sent_at,now()),last_sent_at=now(),error_code=null,
   status=case when status not in('active','needs_review') then status when d.step+1>=jsonb_array_length(c.steps) then 'completed' else 'active' end,
   next_at=now()+make_interval(days=>coalesce((c.steps->(d.step+1)->>'delay_days')::int,0)) where id=r.id;
  if c.pipeline_stages is not null and r.status in('active','needs_review')then
   update public.wrxs_campaign_recipients set status='parked',pipeline_last_delivery_id=d.id where id=r.id;
   perform public.wrxs_pipeline_transition(c.id,r.id,(c.steps->d.step->>'sent_stage_id')::uuid,'sent',null);
  end if;
  if r.first_sent_at is null then
   update public.wrxs_campaign_tag_receipts set sent_at=now()where delivery_id=d.id;
   if r.contact_id is not null then
    delete from public.crm_contact_tags where workspace_id=c.workspace_id and contact_id=r.contact_id and tag_id=any(c.after_send_remove_tags);
    insert into public.crm_contact_tags(workspace_id,contact_id,tag_id,created_by)
     select c.workspace_id,r.contact_id,t.id,c.created_by from public.crm_tags t where t.workspace_id=c.workspace_id and t.id=any(c.after_send_add_tags)on conflict(contact_id,tag_id)do nothing;
   end if;
  end if;
  if r.contact_id is not null then
   insert into public.crm_interactions(workspace_id,contact_id,created_by,occurred_at,channel,activity_kind,title,note,notes,type,link,next_action)
   values(c.workspace_id,r.contact_id,c.created_by,now(),'email',null,coalesce(p_subject,d.subject),coalesce(p_body,d.body),coalesce(p_body,d.body),'email','wrxs-campaign:'||d.id::text,'none');
  end if;
 else
  if p_status='failed' then delete from public.wrxs_campaign_tag_receipts where delivery_id=d.id and sent_at is null;end if;
  update public.wrxs_campaign_recipients set status='needs_review',error_code=coalesce(p_error,'send_outcome_unknown') where id=r.id and status='active';
  update public.wrxs_campaigns set status='paused',error_code=coalesce(p_error,'send_outcome_unknown') where id=c.id and status='running';
 end if;
 if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c.id and status in('active','parked','replied','needs_review','auto_reply'))then update public.wrxs_campaigns set status='completed',updated_at=now() where id=c.id and status in('running','paused');end if;
end $$;
create or replace function public.wrxs_campaign_recover() returns void language plpgsql security definer set search_path='' as $$
begin
 update public.wrxs_campaign_deliveries set status='unknown',error_code='send_outcome_unknown' where status='submitting' and created_at<now()-interval '5 minutes';
 update public.wrxs_campaign_recipients r set status='needs_review',error_code='send_outcome_unknown' where status='active' and exists(select 1 from public.wrxs_campaign_deliveries d where d.recipient_id=r.id and d.status='unknown');
 update public.wrxs_campaigns c set status='paused',error_code='send_outcome_unknown' where status='running' and exists(select 1 from public.wrxs_campaign_recipients r where r.campaign_id=c.id and r.status='needs_review');
 update public.wrxs_campaigns c set status='completed',updated_at=now() where status='running' and pipeline_stages is null and not exists(select 1 from public.wrxs_campaign_recipients r where r.campaign_id=c.id and(r.status in('active','needs_review')or(r.status='auto_reply'and r.step<jsonb_array_length(c.steps))));
end $$;
create or replace function public.wrxs_campaign_control(p_id uuid,p_user uuid,p_action text) returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;
begin
 select * into c from public.wrxs_campaigns where id=p_id and created_by=p_user for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=c.workspace_id and user_id=p_user and role::text in ('owner','admin','contributor') and not only_shopping and not shopping_only) then raise exception 'Campaign access required';end if;
 if p_action in ('launch','resume') then
  if c.archived_at is not null or c.deleted_at is not null then raise exception 'Restore the campaign first';end if;
  if c.error_code='tag_deleted_review_settings'then raise exception 'Review and save campaign settings after tag deletion';end if;
  if (p_action='launch' and c.status<>'draft') or(p_action='resume' and c.status<>'paused') then raise exception 'Campaign cannot start in this state';end if;
  if not exists(select 1 from public.wrxs_mailboxes where id=c.mailbox_id and user_id=p_user and status='connected') then raise exception 'Connect your mailbox first';end if;
  if length(btrim(c.sender_details))<10 then raise exception 'Sender identity and postal address required';end if;
  if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c.id and status in('active','parked')) then raise exception 'Add eligible recipients first';end if;
  if p_action='launch' then
   with assignments as(select id,(row_number()over(order by random())-1)%2 as v from public.wrxs_campaign_recipients where campaign_id=c.id)
    update public.wrxs_campaign_recipients r set variant=case when c.kind='ab' then a.v::int else 0 end,next_at=case when c.pipeline_stages is null then greatest(now(),c.start_at)else greatest(r.next_at,c.start_at)end from assignments a where r.id=a.id;
   insert into public.wrxs_campaign_sync(mailbox_id,since_at) values(c.mailbox_id,now()-interval '2 minutes') on conflict do nothing;
  end if;
  update public.wrxs_campaigns set status='running',error_code=null,updated_at=now() where id=c.id;
 elsif p_action='pause' and c.status='running' then update public.wrxs_campaigns set status='paused',updated_at=now() where id=c.id;
 elsif p_action='cancel' and c.status in('draft','paused','running') then
  update public.wrxs_campaigns set status='cancelled',updated_at=now() where id=c.id;
  update public.wrxs_campaign_recipients set status='stopped' where campaign_id=c.id and status in('active','parked','replied','auto_reply');
 else raise exception 'Invalid campaign action';end if;
end $$;
create or replace function public.wrxs_campaign_add(p_id uuid,p_user uuid,p_contacts uuid[] default null,p_tag uuid default null) returns integer language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;n integer;new_ids uuid[];item uuid;a_count int;b_count int;chosen int;
begin
 select * into c from public.wrxs_campaigns where id=p_id and created_by=p_user and status in('draft','running','paused')and archived_at is null and deleted_at is null for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=c.workspace_id and user_id=p_user and role::text in('owner','admin','contributor') and not only_shopping and not shopping_only) then raise exception 'Active campaign access required';end if;
 if p_tag is not null and not exists(select 1 from public.crm_tags where id=p_tag and workspace_id=c.workspace_id) then raise exception 'Category not in this workspace';end if;
 with inserted as(insert into public.wrxs_campaign_recipients(campaign_id,workspace_id,contact_id,email,data)
 select c.id,c.workspace_id,t.id,lower(btrim(t.email)),jsonb_build_object('first_name',coalesce(t.first_name,''),'last_name',coalesce(t.last_name,''),'name',btrim(concat_ws(' ',t.first_name,t.last_name)),'email',lower(btrim(t.email)),'company',coalesce(co.name,''))
 from public.crm_contacts t left join public.crm_companies co on co.id=t.company_id and co.workspace_id=t.workspace_id
 where t.workspace_id=c.workspace_id and t.is_active and t.email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
 and ((p_tag is not null and exists(select 1 from public.crm_contact_tags ct where ct.workspace_id=c.workspace_id and ct.contact_id=t.id and ct.tag_id=p_tag)) or(p_tag is null and t.id=any(p_contacts)))
 and not exists(select 1 from public.wrxs_email_suppressions s where s.workspace_id=c.workspace_id and s.email=lower(btrim(t.email)))
 and not exists(select 1 from public.crm_contacts twin join public.crm_contact_tags ct on ct.contact_id=twin.id and ct.workspace_id=twin.workspace_id where twin.workspace_id=c.workspace_id and lower(btrim(twin.email))=lower(btrim(t.email)) and ct.tag_id=any(c.after_send_add_tags||c.exclude_tag_ids))
 and not exists(select 1 from public.wrxs_campaign_tag_receipts h where h.workspace_id=c.workspace_id and h.email=lower(btrim(t.email)) and h.tag_id=any(c.after_send_add_tags||c.exclude_tag_ids) and h.sent_at is not null)
 and not exists(select 1 from public.wrxs_campaign_recipients existing where existing.campaign_id=c.id and existing.email=lower(btrim(t.email)))
 order by t.id limit greatest(0,500-(select count(*)from public.wrxs_campaign_recipients where campaign_id=c.id)) on conflict(campaign_id,email)do nothing returning id)select coalesce(array_agg(id),'{}'::uuid[])into new_ids from inserted;
 n:=cardinality(new_ids);
 if c.kind='ab'and n>0 then
  select count(*)filter(where variant=0),count(*)filter(where variant=1)into a_count,b_count from public.wrxs_campaign_recipients where campaign_id=c.id and not(id=any(new_ids));
  for item in select id from unnest(new_ids)t(id)order by random()loop
   chosen:=case when a_count<b_count then 0 when b_count<a_count then 1 else case when random()<0.5 then 0 else 1 end end;
   update public.wrxs_campaign_recipients set variant=chosen where id=item;
   if chosen=0 then a_count:=a_count+1;else b_count:=b_count+1;end if;
  end loop;
 end if;
 if c.pipeline_stages is not null then foreach item in array new_ids loop perform public.wrxs_pipeline_queue(c.id,item,false);end loop;end if;
 return n;
end $$;
create or replace function public.wrxs_campaign_save(p_id uuid,p_workspace uuid,p_user uuid,p_values jsonb)returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;v public.wrxs_campaigns%rowtype;i int;item public.wrxs_campaign_recipients%rowtype;target uuid;
begin
 select * into c from public.wrxs_campaigns where id=p_id and workspace_id=p_workspace and created_by=p_user and deleted_at is null and archived_at is null for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=p_user and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only)then raise exception 'Campaign access required';end if;
 if c.status not in('draft','paused')then return jsonb_build_object('error','pause_before_editing');end if;
 if exists(select 1 from public.wrxs_campaign_deliveries where campaign_id=c.id and status in('submitting','unknown'))then return jsonb_build_object('error','pending_campaign_send');end if;
 v:=jsonb_populate_record(c,p_values);
 if c.status='paused' then
  if v.kind<>c.kind or v.mailbox_id is distinct from c.mailbox_id or (case when v.pipeline_stages is not null then jsonb_array_length(v.steps)<jsonb_array_length(c.steps)else jsonb_array_length(v.steps)<>jsonb_array_length(c.steps)end)then return jsonb_build_object('error','campaign_structure_locked');end if;
  for i in 0..jsonb_array_length(c.steps)-1 loop
   if c.pipeline_stages is not null and v.steps->i->>'id'is distinct from c.steps->i->>'id'then return jsonb_build_object('error','pipeline_email_identity_locked');end if;
   if jsonb_array_length(v.steps->i->'variants')<>jsonb_array_length(c.steps->i->'variants')then return jsonb_build_object('error','campaign_structure_locked');end if;
  end loop;
  -- These sends were definitively rejected by Microsoft. Drop the unsent
  -- rate-limit attempt so a retry reserves the current marker settings.
  delete from public.wrxs_campaign_deliveries where campaign_id=c.id and status='failed'and error_code='microsoft_rate_limited';
 end if;
 update public.wrxs_campaigns set name=v.name,kind=v.kind,mailbox_id=v.mailbox_id,steps=v.steps,sender_details=v.sender_details,pipeline_stages=v.pipeline_stages,initial_stage_id=v.initial_stage_id,
 start_at=v.start_at,time_zone=v.time_zone,window_start=v.window_start,window_end=v.window_end,weekdays=v.weekdays,daily_limit=v.daily_limit,interval_minutes=v.interval_minutes,track_opens=v.track_opens,track_clicks=v.track_clicks,experiment_brief=v.experiment_brief,
 after_send_add_tags=v.after_send_add_tags,after_send_remove_tags=v.after_send_remove_tags,exclude_tag_ids=v.exclude_tag_ids,
 error_code=case when error_code='tag_deleted_review_settings'then null else error_code end,updated_at=now()where id=c.id returning * into c;
 if c.status='paused'and c.pipeline_stages is null then
  update public.wrxs_campaign_recipients set next_at=greatest(now(),c.start_at,case when step=0 then now()else last_sent_at+make_interval(days=>coalesce((c.steps->step->>'delay_days')::int,0))end)where campaign_id=c.id and status='active';
 end if;
 if c.pipeline_stages is not null then
  update public.wrxs_campaign_deliveries set rule_id=(c.steps->step->>'id')::uuid where campaign_id=c.id and rule_id is null;
  for item in select * from public.wrxs_campaign_recipients where campaign_id=c.id order by id for update loop
   if item.pipeline_stage_id is null then
    target:=case when item.step=0 and item.first_sent_at is null then c.initial_stage_id when item.step>=jsonb_array_length(c.steps)or item.status in('replied','completed')then(c.steps->greatest(0,least(item.step-1,jsonb_array_length(c.steps)-1))->>'sent_stage_id')::uuid else(c.steps->item.step->'start_stage_ids'->>0)::uuid end;
    update public.wrxs_campaign_recipients set pipeline_stage_id=target,stage_entered_at=coalesce(last_sent_at,now()),pipeline_last_delivery_id=(select id from public.wrxs_campaign_deliveries where recipient_id=item.id and status='accepted'order by accepted_at desc,step desc limit 1)where id=item.id;
   end if;
   if item.status in('active','parked','completed')then perform public.wrxs_pipeline_queue(c.id,item.id,false);end if;
  end loop;
 end if;
 return jsonb_build_object('campaign',to_jsonb(c));
end $$;
create or replace function public.wrxs_campaign_feedback(p_mailbox uuid,p_message text,p_email text,p_kind text,p_time timestamptz,p_refs text[],p_excerpt text,p_intent text)returns void language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;r public.wrxs_campaign_recipients%rowtype;campaign_count int;how text:='thread';
begin
 perform id from public.wrxs_campaigns where mailbox_id=p_mailbox order by id for update;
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
 perform public.wrxs_pipeline_reply(id,false)from public.wrxs_campaign_feedback where mailbox_id=p_mailbox and message_id=p_message and source_email=lower(btrim(p_email));
end $$;

do $$declare f text;begin foreach f in array array['wrxs_validate_pipeline()','wrxs_pipeline_queue(uuid,uuid,boolean)','wrxs_pipeline_transition(uuid,uuid,uuid,text,uuid)','wrxs_campaign_move(uuid,uuid,uuid,uuid,uuid,boolean)','wrxs_pipeline_tick(uuid)','wrxs_pipeline_reply(uuid,boolean)']loop execute 'revoke all on function public.'||f||' from public,anon,authenticated';execute 'grant execute on function public.'||f||' to service_role';end loop;end $$;
create or replace function public.wrxs_campaign_signal(p_mailbox uuid,p_email text,p_kind text,p_time timestamptz) returns void language plpgsql security definer set search_path='' as $$
declare r record;
begin
 if p_kind not in('replied','bounced','auto_reply')then return;end if;
 for r in select rr.id,rr.workspace_id,rr.email from public.wrxs_campaign_recipients rr join public.wrxs_campaigns c on c.id=rr.campaign_id
 where c.mailbox_id=p_mailbox and rr.email=lower(p_email) and rr.first_sent_at is not null and p_time>=rr.first_sent_at and rr.status in('active','parked','completed','auto_reply')loop
  update public.wrxs_campaign_recipients set status=p_kind where id=r.id;
  if p_kind='bounced' then insert into public.wrxs_email_suppressions(workspace_id,email,reason)values(r.workspace_id,r.email,'bounced') on conflict do nothing;end if;
 end loop;
end $$;
commit;
