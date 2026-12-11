begin;
alter table public.wrxs_campaigns
 add column after_send_add_tags uuid[] not null default '{}',
 add column after_send_remove_tags uuid[] not null default '{}',
 add column exclude_tag_ids uuid[] not null default '{}';

-- A reservation spans the external send. The unique key also covers duplicate
-- contact records and different mailboxes campaigning to the same address.
create table public.wrxs_campaign_tag_receipts (
 workspace_id uuid not null references public.workspaces(id) on delete cascade,
 email text not null, tag_id uuid not null,
 delivery_id uuid not null references public.wrxs_campaign_deliveries(id) on delete cascade,
 sent_at timestamptz, primary key(workspace_id,email,tag_id)
);
alter table public.wrxs_campaign_tag_receipts enable row level security;
revoke all on public.wrxs_campaign_tag_receipts from public,anon,authenticated;
grant all on public.wrxs_campaign_tag_receipts to service_role;

create function public.wrxs_validate_campaign_tags() returns trigger language plpgsql security definer set search_path='' as $$
declare ids uuid[];
begin
 if tg_op='UPDATE' and old.status<>'draft' and
 (new.after_send_add_tags is distinct from old.after_send_add_tags or new.after_send_remove_tags is distinct from old.after_send_remove_tags or new.exclude_tag_ids is distinct from old.exclude_tag_ids)then raise exception 'Only draft campaign tag settings can be edited';end if;
 ids:=new.after_send_add_tags||new.after_send_remove_tags||new.exclude_tag_ids;
 if cardinality(new.after_send_add_tags)>20 or cardinality(new.after_send_remove_tags)>20 or cardinality(new.exclude_tag_ids)>20 or array_position(ids,null)is not null then raise exception 'Choose up to 20 tags per setting';end if;
 if new.after_send_add_tags && new.after_send_remove_tags then raise exception 'A tag cannot be both added and removed';end if;
 if exists(select 1 from unnest(ids)t(id)where not exists(select 1 from public.crm_tags ct where ct.id=t.id and ct.workspace_id=new.workspace_id))then raise exception 'Campaign tags must belong to this workspace';end if;
 return new;
end $$;
create trigger wrxs_campaign_tags_validate before insert or update of after_send_add_tags,after_send_remove_tags,exclude_tag_ids,workspace_id on public.wrxs_campaigns for each row execute function public.wrxs_validate_campaign_tags();
revoke all on function public.wrxs_validate_campaign_tags() from public,anon,authenticated;

create or replace function public.wrxs_campaign_add(p_id uuid,p_user uuid,p_contacts uuid[] default null,p_tag uuid default null) returns integer language plpgsql security definer set search_path='' as $$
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
 and not exists(select 1 from public.crm_contacts twin join public.crm_contact_tags ct on ct.contact_id=twin.id and ct.workspace_id=twin.workspace_id where twin.workspace_id=c.workspace_id and lower(btrim(twin.email))=lower(btrim(t.email)) and ct.tag_id=any(c.after_send_add_tags||c.exclude_tag_ids))
 and not exists(select 1 from public.wrxs_campaign_tag_receipts h where h.workspace_id=c.workspace_id and h.email=lower(btrim(t.email)) and h.tag_id=any(c.after_send_add_tags||c.exclude_tag_ids) and h.sent_at is not null)
 and not exists(select 1 from public.wrxs_campaign_recipients existing where existing.campaign_id=c.id and existing.email=lower(btrim(t.email)))
 order by t.id limit greatest(0,500-(select count(*)from public.wrxs_campaign_recipients where campaign_id=c.id)) on conflict(campaign_id,email)do nothing;
 get diagnostics n=row_count;return n;
end $$;

create or replace function public.wrxs_campaign_claim(p_mailbox uuid,p_lease uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;r public.wrxs_campaign_recipients%rowtype;d public.wrxs_campaign_deliveries%rowtype;cap int;marker uuid;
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
 if r.step=0 and (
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
 insert into public.wrxs_campaign_deliveries(campaign_id,recipient_id,step,status,message_id)values(c.id,r.id,r.step,'submitting','wrxs-'||gen_random_uuid()::text||'@wrxs.cc')returning * into d;
 if r.step=0 then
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
 select * into d from public.wrxs_campaign_deliveries where id=p_delivery for update;
 if d.id is null or d.status not in('submitting','unknown') or p_status not in('accepted','unknown','failed')then return;end if;
 select * into r from public.wrxs_campaign_recipients where id=d.recipient_id for update;select * into c from public.wrxs_campaigns where id=d.campaign_id;
 update public.wrxs_campaign_deliveries set status=p_status,subject=coalesce(p_subject,subject),body=coalesce(p_body,body),error_code=p_error,accepted_at=case when p_status='accepted' then now() else null end where id=d.id;
 if p_status='accepted' then
  update public.wrxs_campaign_recipients set step=d.step+1,first_sent_at=coalesce(first_sent_at,now()),last_sent_at=now(),error_code=null,
   status=case when status not in('active','needs_review') then status when d.step+1>=jsonb_array_length(c.steps) then 'completed' else 'active' end,
   next_at=now()+make_interval(days=>coalesce((c.steps->(d.step+1)->>'delay_days')::int,0)) where id=r.id;
  if d.step=0 then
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
 if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c.id and status in('active','needs_review','auto_reply'))then update public.wrxs_campaigns set status='completed',updated_at=now() where id=c.id and status in('running','paused');end if;
end $$;

commit;
