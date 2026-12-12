begin;
insert into auth.users values('11111111-1111-4111-8111-111111111111');
insert into public.workspaces(id,name,created_by)values('22222222-2222-4222-8222-222222222222','QA','11111111-1111-4111-8111-111111111111');
insert into public.workspace_members(workspace_id,user_id,role)values('22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111111','owner');
insert into public.wrxs_mailboxes(id,user_id,account_id,email,encrypted_cache)values('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','account','sender@example.invalid','cipher');
insert into public.crm_contacts(id,workspace_id,first_name,email)values('44444444-4444-4444-8444-444444444444','22222222-2222-4222-8222-222222222222','Alex','lead@example.invalid');
insert into public.crm_tags(id,workspace_id,name)values('55555555-5555-4555-8555-555555555555','22222222-2222-4222-8222-222222222222','Tour prospects');
insert into public.crm_contact_tags(workspace_id,contact_id,tag_id)values('22222222-2222-4222-8222-222222222222','44444444-4444-4444-8444-444444444444','55555555-5555-4555-8555-555555555555');
insert into public.wrxs_campaigns(id,workspace_id,created_by,mailbox_id,name,kind,steps,sender_details,time_zone,window_start,window_end,weekdays,start_at) values
('66666666-6666-4666-8666-666666666666','22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111111','33333333-3333-4333-8333-333333333333','QA sequence','sequence','[{"delay_days":0,"variants":[{"subject":"Hi","body":"Body"}]},{"delay_days":3,"variants":[{"subject":"Follow-up","body":"Body"}]}]','Example Company, postal address','UTC',0,24,array[0,1,2,3,4,5,6],now()-interval '1 day');

update public.wrxs_campaigns set kind='ab',steps='[{"delay_days":0,"variants":[{"subject":"A","body":"A"},{"subject":"B","body":"B"}]}]';
insert into public.crm_contacts(id,workspace_id,email)select md5('new lead '||n)::uuid,'22222222-2222-4222-8222-222222222222','new'||n||'@example.invalid'from generate_series(1,9)n;
insert into public.crm_contact_tags(workspace_id,contact_id,tag_id)select workspace_id,id,'55555555-5555-4555-8555-555555555555'from public.crm_contacts on conflict do nothing;
set local role service_role;
do $$declare cid uuid:='66666666-6666-4666-8666-666666666666';uid uuid:='11111111-1111-4111-8111-111111111111';tag uuid:='55555555-5555-4555-8555-555555555555';original int;n int;begin
 perform public.wrxs_campaign_add(cid,uid,array['44444444-4444-4444-8444-444444444444'::uuid]);perform public.wrxs_campaign_control(cid,uid,'launch');
 select variant into original from public.wrxs_campaign_recipients where campaign_id=cid and email='lead@example.invalid';
 n:=public.wrxs_campaign_add(cid,uid,null,tag);if n<>9 then raise exception 'Live category enrollment failed';end if;
 if(select variant from public.wrxs_campaign_recipients where campaign_id=cid and email='lead@example.invalid')<>original then raise exception 'Existing A/B assignment changed';end if;
 if(select abs(count(*)filter(where variant=0)-count(*)filter(where variant=1))from public.wrxs_campaign_recipients where campaign_id=cid)>1 then raise exception 'New A/B cohort not balanced';end if;
 if exists(select 1 from public.wrxs_campaign_recipients where campaign_id=cid and(step<>0 or first_sent_at is not null))then raise exception 'Enrollment sent or advanced a lead';end if;
 if public.wrxs_campaign_add(cid,uid,null,tag)<>0 then raise exception 'Duplicate enrollment allowed';end if;
 perform public.wrxs_campaign_control(cid,uid,'pause');
 insert into public.crm_contacts(id,workspace_id,email)values(md5('paused lead')::uuid,'22222222-2222-4222-8222-222222222222','paused@example.invalid');
 if public.wrxs_campaign_add(cid,uid,array[md5('paused lead')::uuid])<>1 then raise exception 'Paused enrollment failed';end if;
 if(select status from public.wrxs_campaigns where id=cid)<>'paused'then raise exception 'Enrollment resumed campaign';end if;
 perform public.wrxs_campaign_lifecycle(cid,'22222222-2222-4222-8222-222222222222',uid,'archive');
 begin perform public.wrxs_campaign_add(cid,uid,null,tag);raise exception 'Archived enrollment allowed';exception when raise_exception then if sqlerrm='Archived enrollment allowed'then raise;end if;end;
 begin perform public.wrxs_campaign_add(cid,gen_random_uuid(),null,tag);raise exception 'Foreign enrollment allowed';exception when raise_exception then if sqlerrm='Foreign enrollment allowed'then raise;end if;end;
end $$;
reset role;
rollback;
select 'PASS: live/paused category enrollment, existing-recipient preservation, balanced incremental A/B, deduplication, first-step scheduling, no auto-send/resume and archived/foreign rejection' result;
