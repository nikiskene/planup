-- Isolated fixture schema only. Run through the PGlite harness; never against production data.
begin;
insert into public.workspace_members values
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','owner',false,false),
 ('10000000-0000-4000-8000-000000000002','20000000-0000-4000-8000-000000000001','owner',false,false),
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000002','viewer',false,false),
 ('10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000003','contributor',true,false);
insert into public.crm_contacts values
 ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001'),
 ('30000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001'),
 ('30000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002');
insert into public.crm_tags values
 ('40000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001'),
 ('40000000-0000-4000-8000-000000000002','10000000-0000-4000-8000-000000000001'),
 ('40000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000002');
insert into public.crm_contact_tags values('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001');
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000001',true);
do $$
declare w uuid:='10000000-0000-4000-8000-000000000001';a uuid:='30000000-0000-4000-8000-000000000001';b uuid:='30000000-0000-4000-8000-000000000002';other_contact uuid:='30000000-0000-4000-8000-000000000003';old_tag uuid:='40000000-0000-4000-8000-000000000001';new_tag uuid:='40000000-0000-4000-8000-000000000002';foreign_tag uuid:='40000000-0000-4000-8000-000000000003';r jsonb;before_count integer;
begin
 if has_function_privilege('anon','public.wrxs_bulk_lead_tags(uuid,uuid[],uuid[],text)','execute')then raise exception 'Anonymous execution allowed';end if;
 r:=public.wrxs_bulk_lead_tags(w,array[a,b,a],array[new_tag,new_tag],'add');
 if(r->>'leads')::int<>2 or(r->>'added')::int<>2 or(select count(*)from public.crm_contact_tags)<>3 then raise exception 'Add/deduplication failed';end if;
 r:=public.wrxs_bulk_lead_tags(w,array[a,b],array[new_tag],'add');if(r->>'added')::int<>0 then raise exception 'Repeat add duplicated tags';end if;
 r:=public.wrxs_bulk_lead_tags(w,array[a],array[new_tag],'remove');
 if not exists(select 1 from public.crm_contact_tags where contact_id=a and tag_id=old_tag)or exists(select 1 from public.crm_contact_tags where contact_id=a and tag_id=new_tag)then raise exception 'Remove changed unrelated tags';end if;
 select count(*)into before_count from public.crm_contact_tags;
 begin perform public.wrxs_bulk_lead_tags(w,array[a,other_contact],array[old_tag],'replace');raise exception 'Foreign contact accepted';exception when raise_exception then if sqlerrm not like 'Some selected leads%'then raise;end if;end;
 begin perform public.wrxs_bulk_lead_tags(w,array[a],array[foreign_tag],'replace');raise exception 'Foreign tag accepted';exception when raise_exception then if sqlerrm not like 'Some tags%'then raise;end if;end;
 if(select count(*)from public.crm_contact_tags)<>before_count then raise exception 'Rejected changes were not atomic';end if;
 r:=public.wrxs_bulk_lead_tags(w,array[b],array[old_tag],'replace');
 if(r->>'removed')::int<>1 or(r->>'added')::int<>1 or exists(select 1 from public.crm_contact_tags where contact_id=b and tag_id<>old_tag)then raise exception 'Replace failed';end if;
 r:=public.wrxs_bulk_lead_tags(w,array[a],'{}'::uuid[],'replace');
 if exists(select 1 from public.crm_contact_tags where contact_id=a)or not exists(select 1 from public.crm_contact_tags where contact_id=b and tag_id=old_tag)then raise exception 'Explicit clear changed other leads';end if;
 begin perform public.wrxs_bulk_lead_tags(w,array[a],'{}'::uuid[],'add');raise exception 'Empty add accepted';exception when raise_exception then if sqlerrm<>'Choose at least one tag'then raise;end if;end;
 perform set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000002',true);
 begin perform public.wrxs_bulk_lead_tags(w,array[a],array[new_tag],'add');raise exception 'Viewer accepted';exception when raise_exception then if sqlerrm<>'Workspace write access required'then raise;end if;end;
 perform set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000003',true);
 begin perform public.wrxs_bulk_lead_tags(w,array[a],array[new_tag],'add');raise exception 'Shopping-only accepted';exception when raise_exception then if sqlerrm<>'Workspace write access required'then raise;end if;end;
 perform set_config('request.jwt.claim.sub','',true);
 begin perform public.wrxs_bulk_lead_tags(w,array[a],array[new_tag],'add');raise exception 'Unsigned accepted';exception when raise_exception then if sqlerrm<>'Sign in to edit lead tags'then raise;end if;end;
end $$;
reset role;
rollback;
select 'PASS: add/remove/replace/clear, preservation of other tags and leads, idempotency, duplicate IDs, workspace isolation, atomic rejection, viewer/shopping/unsigned denial' result;
