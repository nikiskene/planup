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

insert into public.wrxs_mailboxes(id,user_id,account_id,email,encrypted_cache)values('33333333-3333-4333-8333-333333333334','11111111-1111-4111-8111-111111111111','account-2','sender2@example.invalid','cipher');
insert into public.crm_tags(id,workspace_id,name)values('55555555-5555-4555-8555-555555555556','22222222-2222-4222-8222-222222222222','CES Campaign sent'),('55555555-5555-4555-8555-555555555557','22222222-2222-4222-8222-222222222222','Keep me');
insert into public.crm_contact_tags(workspace_id,contact_id,tag_id)values('22222222-2222-4222-8222-222222222222','44444444-4444-4444-8444-444444444444','55555555-5555-4555-8555-555555555557');
update public.wrxs_campaigns set after_send_add_tags=array['55555555-5555-4555-8555-555555555556'::uuid],after_send_remove_tags=array['55555555-5555-4555-8555-555555555555'::uuid];
insert into public.wrxs_campaigns(id,workspace_id,created_by,mailbox_id,name,kind,steps,sender_details,time_zone,window_start,window_end,weekdays,start_at,after_send_add_tags)
select '66666666-6666-4666-8666-666666666667',workspace_id,created_by,'33333333-3333-4333-8333-333333333334','Another CES campaign','ab','[{"delay_days":0,"variants":[{"subject":"A","body":"Body A"},{"subject":"B","body":"Body B"}]}]',sender_details,time_zone,window_start,window_end,weekdays,start_at,after_send_add_tags from public.wrxs_campaigns limit 1;
set local role service_role;
do $$declare result jsonb;d uuid;d2 uuid;r uuid;n int;lease uuid:=gen_random_uuid();lease2 uuid:=gen_random_uuid();owner_id uuid:='11111111-1111-4111-8111-111111111111';c1 uuid:='66666666-6666-4666-8666-666666666666';c2 uuid:='66666666-6666-4666-8666-666666666667';mid uuid:='33333333-3333-4333-8333-333333333333';mid2 uuid:='33333333-3333-4333-8333-333333333334';contact uuid:='44444444-4444-4444-8444-444444444444';sent_tag uuid:='55555555-5555-4555-8555-555555555556';begin
 if has_table_privilege('authenticated','public.wrxs_campaign_tag_receipts','select')then raise exception 'Send history exposed';end if;
 -- A stale or foreign category must never permit a service-role write.
 begin update public.wrxs_campaigns set exclude_tag_ids=array[gen_random_uuid()]where id=c1;raise exception 'Missing tag accepted';exception when raise_exception then if sqlerrm='Missing tag accepted'then raise;end if;end;
 begin update public.wrxs_campaigns set after_send_remove_tags=after_send_add_tags where id=c1;raise exception 'Contradictory tags accepted';exception when raise_exception then if sqlerrm='Contradictory tags accepted'then raise;end if;end;
 perform public.wrxs_campaign_add(c1,owner_id,array[contact]);perform public.wrxs_campaign_add(c2,owner_id,array[contact]);
 perform public.wrxs_campaign_control(c1,owner_id,'launch');perform public.wrxs_campaign_control(c2,owner_id,'launch');
 perform public.wrxs_claim_mailbox(mid,owner_id,lease,false);perform public.wrxs_claim_mailbox(mid2,owner_id,lease2,false);
 result:=public.wrxs_campaign_claim(mid,lease);if result is null then raise exception 'First campaign not claimed';end if;d:=(result->'delivery'->>'id')::uuid;r:=(result->'recipient'->>'id')::uuid;
 if exists(select 1 from public.crm_contact_tags where contact_id=contact and tag_id=sent_tag)then raise exception 'Tagged before send';end if;
 if public.wrxs_campaign_claim(mid2,lease2)is not null then raise exception 'Same address claimed by two campaigns';end if;
 if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c2 and error_code='waiting_for_other_campaign')then raise exception 'Pending reservation was not deferred';end if;
 -- Unknown outcome holds the reservation and does not change tags or Interactions.
 perform public.wrxs_campaign_finish(d,'unknown',null,null,'send_outcome_unknown');
 if exists(select 1 from public.crm_contact_tags where contact_id=contact and tag_id=sent_tag)or exists(select 1 from public.crm_interactions)then raise exception 'Unknown send changed CRM';end if;
 update public.wrxs_campaign_recipients set next_at=now()-interval '1 minute' where campaign_id=c2;
 if public.wrxs_campaign_claim(mid2,lease2)is not null then raise exception 'Unknown outcome allowed duplicate';end if;
 perform public.wrxs_campaign_finish(d,'accepted','Hi Alex','Personalised body');perform public.wrxs_campaign_finish(d,'accepted','Hi Alex','Personalised body');
 if(select count(*)from public.crm_interactions where contact_id=contact and title='Hi Alex'and notes='Personalised body')<>1 then raise exception 'Interactions event missing or duplicated';end if;
 if not exists(select 1 from public.crm_contact_tags where contact_id=contact and tag_id=sent_tag)or exists(select 1 from public.crm_contact_tags where contact_id=contact and tag_id='55555555-5555-4555-8555-555555555555')or not exists(select 1 from public.crm_contact_tags where contact_id=contact and tag_id='55555555-5555-4555-8555-555555555557')then raise exception 'Tag add/remove/preservation failed';end if;
 update public.wrxs_campaign_recipients set next_at=now()-interval '1 minute' where campaign_id=c2;
 if public.wrxs_campaign_claim(mid2,lease2)is not null then raise exception 'Queued duplicate sent';end if;
 if not exists(select 1 from public.wrxs_campaign_recipients where campaign_id=c2 and status='stopped'and error_code='already_tagged_or_sent')then raise exception 'Previously sent address not stopped';end if;
 -- An intended follow-up in the original sequence must still send.
 update public.wrxs_campaigns set status='running'where id=c1;
 update public.wrxs_campaign_recipients set next_at=now()-interval '1 minute'where id=r;
 update public.wrxs_campaign_deliveries set created_at=now()-interval '1 day'where id=d;
 result:=public.wrxs_campaign_claim(mid,lease);if result is null or(result->'recipient'->>'step')::int<>1 then raise exception 'Sent tag blocked intended sequence follow-up';end if;
 d2:=(result->'delivery'->>'id')::uuid;perform public.wrxs_campaign_finish(d2,'accepted','Follow-up','Body');
 if(select count(*)from public.crm_interactions where contact_id=contact)<>2 then raise exception 'Follow-up interaction missing';end if;
 -- New draft must reject historical recipients, even if marker was removed.
 delete from public.crm_contact_tags where contact_id=contact and tag_id=sent_tag;
 update public.wrxs_campaigns set status='draft'where id=c2;delete from public.wrxs_campaign_recipients where campaign_id=c2;
 n:=public.wrxs_campaign_add(c2,owner_id,array[contact]);if n<>0 then raise exception 'Historical send protection lost when tag removed';end if;
 -- A second CRM record with the same normalized email is also excluded.
 insert into public.crm_contacts(id,workspace_id,email)values('44444444-4444-4444-8444-444444444445','22222222-2222-4222-8222-222222222222',' LEAD@example.invalid ');
 n:=public.wrxs_campaign_add(c2,owner_id,array['44444444-4444-4444-8444-444444444445'::uuid]);if n<>0 then raise exception 'Duplicate contact bypassed email protection';end if;
 -- Definitively rejected sends leave no sent tags, no event and no reservation.
 insert into public.crm_contacts(id,workspace_id,email)values('44444444-4444-4444-8444-444444444446','22222222-2222-4222-8222-222222222222','new@example.invalid');
 perform public.wrxs_campaign_add(c2,owner_id,array['44444444-4444-4444-8444-444444444446'::uuid]);perform public.wrxs_campaign_control(c2,owner_id,'launch');
 result:=public.wrxs_campaign_claim(mid2,lease2);if result is null then raise exception 'New lead blocked';end if;d2:=(result->'delivery'->>'id')::uuid;
 perform public.wrxs_campaign_finish(d2,'failed',null,null,'microsoft_rejected');
 if exists(select 1 from public.wrxs_campaign_tag_receipts where delivery_id=d2)or exists(select 1 from public.crm_contact_tags where contact_id='44444444-4444-4444-8444-444444444446')then raise exception 'Rejected send retained reservation or changed tags';end if;
end $$;
reset role;
rollback;
select 'PASS: Interactions content/idempotency; accepted-only tag add/remove; tag preservation; cross-campaign pending/unknown/sent protection; normalized email dedup; historical marker protection; intended follow-ups; known-rejection release; tag validation and private history' result;
