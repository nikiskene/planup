begin;
alter table public.wrxs_campaigns add column archived_at timestamptz,add column deleted_at timestamptz;
create index wrxs_campaign_visible on public.wrxs_campaigns(workspace_id,created_by,archived_at,created_at desc)where deleted_at is null;

-- Keep delivery records and sent-tag receipts when removing a campaign from the
-- UI: deleting its history must not make a contacted lead eligible again.
create function public.wrxs_campaign_lifecycle(p_id uuid,p_workspace uuid,p_user uuid,p_action text)returns void language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;
begin
 select * into c from public.wrxs_campaigns where id=p_id and workspace_id=p_workspace and created_by=p_user and deleted_at is null for update;
 if c.id is null or not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=p_user and role::text in('owner','admin','contributor')and not only_shopping and not shopping_only)then raise exception 'Campaign access required';end if;
 if p_action='archive' then
  update public.wrxs_campaigns set archived_at=coalesce(archived_at,now()),status=case when status='running'then 'paused'else status end,updated_at=now()where id=c.id;
 elsif p_action='restore' then
  update public.wrxs_campaigns set archived_at=null,updated_at=now()where id=c.id;
 elsif p_action='delete' then
  update public.wrxs_campaigns set deleted_at=now(),status='cancelled',updated_at=now()where id=c.id;
  update public.wrxs_campaign_recipients set status='stopped'where campaign_id=c.id and status in('active','auto_reply','needs_review');
 else raise exception 'Invalid campaign action';end if;
end $$;
revoke all on function public.wrxs_campaign_lifecycle(uuid,uuid,uuid,text)from public,anon,authenticated;
grant execute on function public.wrxs_campaign_lifecycle(uuid,uuid,uuid,text)to service_role;

create function public.wrxs_campaign_lifecycle_guard()returns trigger language plpgsql set search_path='' as $$
begin
 if new.status='running'and(new.archived_at is not null or new.deleted_at is not null)then raise exception 'Restore the campaign before resuming';end if;
 return new;
end $$;
create trigger wrxs_campaign_lifecycle_guard before insert or update on public.wrxs_campaigns for each row execute function public.wrxs_campaign_lifecycle_guard();
revoke all on function public.wrxs_campaign_lifecycle_guard()from public,anon,authenticated;
create or replace function public.wrxs_validate_campaign_tags() returns trigger language plpgsql security definer set search_path='' as $$
declare ids uuid[];
begin
 if tg_op='UPDATE' and old.status not in('draft','paused') and not(new.after_send_add_tags <@ old.after_send_add_tags and new.after_send_remove_tags <@ old.after_send_remove_tags and new.exclude_tag_ids <@ old.exclude_tag_ids) and
 (new.after_send_add_tags is distinct from old.after_send_add_tags or new.after_send_remove_tags is distinct from old.after_send_remove_tags or new.exclude_tag_ids is distinct from old.exclude_tag_ids)then raise exception 'Only draft campaign tag settings can be edited';end if;
 ids:=new.after_send_add_tags||new.after_send_remove_tags||new.exclude_tag_ids;
 if cardinality(new.after_send_add_tags)>20 or cardinality(new.after_send_remove_tags)>20 or cardinality(new.exclude_tag_ids)>20 or array_position(ids,null)is not null then raise exception 'Choose up to 20 tags per setting';end if;
 if new.after_send_add_tags && new.after_send_remove_tags then raise exception 'A tag cannot be both added and removed';end if;
 if exists(select 1 from unnest(ids)t(id)where not exists(select 1 from public.crm_tags ct where ct.id=t.id and ct.workspace_id=new.workspace_id))then raise exception 'Campaign tags must belong to this workspace';end if;
 return new;
end $$;

create function public.wrxs_campaign_save(p_id uuid,p_workspace uuid,p_user uuid,p_values jsonb)returns jsonb language plpgsql security definer set search_path='' as $$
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
 start_at=v.start_at,time_zone=v.time_zone,window_start=v.window_start,window_end=v.window_end,weekdays=v.weekdays,daily_limit=v.daily_limit,interval_minutes=v.interval_minutes,
 after_send_add_tags=v.after_send_add_tags,after_send_remove_tags=v.after_send_remove_tags,exclude_tag_ids=v.exclude_tag_ids,
 error_code=case when error_code='tag_deleted_review_settings'then null else error_code end,updated_at=now()where id=c.id returning * into c;
 if c.status='paused' then
  update public.wrxs_campaign_recipients set next_at=greatest(now(),c.start_at,case when step=0 then now()else last_sent_at+make_interval(days=>coalesce((c.steps->step->>'delay_days')::int,0))end)where campaign_id=c.id and status='active';
 end if;
 return jsonb_build_object('campaign',to_jsonb(c));
end $$;
revoke all on function public.wrxs_campaign_save(uuid,uuid,uuid,jsonb)from public,anon,authenticated;
grant execute on function public.wrxs_campaign_save(uuid,uuid,uuid,jsonb)to service_role;

create function public.wrxs_deleted_tag_campaigns()returns trigger language plpgsql security definer set search_path='' as $$
declare c public.wrxs_campaigns%rowtype;
begin
 for c in select * from public.wrxs_campaigns where workspace_id=old.workspace_id and old.id=any(after_send_add_tags||after_send_remove_tags||exclude_tag_ids)order by id for update loop
  if c.deleted_at is null and exists(select 1 from public.wrxs_campaign_deliveries where campaign_id=c.id and status in('submitting','unknown'))then raise exception 'Wait for pending sends or resolve uncertain sends before deleting this tag';end if;
  update public.wrxs_campaigns set status=case when status='running'then 'paused'else status end where id=c.id;
  update public.wrxs_campaigns set after_send_add_tags=array_remove(after_send_add_tags,old.id),after_send_remove_tags=array_remove(after_send_remove_tags,old.id),exclude_tag_ids=array_remove(exclude_tag_ids,old.id),
   error_code=case when status in('draft','paused')and deleted_at is null then 'tag_deleted_review_settings'else error_code end,updated_at=now()where id=c.id;
 end loop;
 return old;
end $$;
create trigger wrxs_deleted_tag_campaigns before delete on public.crm_tags for each row execute function public.wrxs_deleted_tag_campaigns();
revoke all on function public.wrxs_deleted_tag_campaigns()from public,anon,authenticated;

create function public.wrxs_delete_lead_tag(p_workspace uuid,p_tag uuid)returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=auth.uid();n int;campaign_count int;
begin
 if actor is null or not exists(select 1 from public.workspace_members where workspace_id=p_workspace and user_id=actor and(role::text in('owner','admin')or can_manage_members)and not only_shopping and not shopping_only)then raise exception 'Tag management access required';end if;
 perform 1 from public.crm_tags where id=p_tag and workspace_id=p_workspace for update;
 if not found then raise exception 'Tag not found';end if;
 select count(*)into n from public.crm_contact_tags where workspace_id=p_workspace and tag_id=p_tag;
 select count(*)into campaign_count from public.wrxs_campaigns where workspace_id=p_workspace and deleted_at is null and p_tag=any(after_send_add_tags||after_send_remove_tags||exclude_tag_ids);
 delete from public.crm_tags where id=p_tag and workspace_id=p_workspace;
 return jsonb_build_object('leads',n,'campaigns',campaign_count);
end $$;
revoke all on function public.wrxs_delete_lead_tag(uuid,uuid)from public,anon;
grant execute on function public.wrxs_delete_lead_tag(uuid,uuid)to authenticated,service_role;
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

commit;
