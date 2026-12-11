-- Isolated database only; rolled back. Requires two test members/workspaces below.
begin;
insert into public.workspaces(id,name,created_by) values('11111111-1111-4111-8111-111111111111','Prospect QA','22222222-2222-4222-8222-222222222222'),('33333333-3333-4333-8333-333333333333','Other QA','22222222-2222-4222-8222-222222222222');
insert into public.workspace_members(workspace_id,user_id,role,only_shopping,shopping_only) values('11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222','owner',false,false);
insert into public.wrxs_prospects(workspace_id,person_id,profile,email,email_status,revealed_at) values
 ('11111111-1111-4111-8111-111111111111','1','{"first_name":"Alex","last_name":"Example","company":"Example Co","company_url":"https://example.invalid","linkedin_url":"https://www.linkedin.com/in/example"}','alex@example.invalid','verified',now()),
 ('11111111-1111-4111-8111-111111111111','2','{"first_name":"Second","company":"Example Co"}','alex@example.invalid','verified',now()),
 ('11111111-1111-4111-8111-111111111111','3','{"first_name":"Unknown"}',null,null,now()),
 ('33333333-3333-4333-8333-333333333333','4','{"first_name":"Other"}','other@example.invalid','verified',now());
set local role service_role;
do $$ declare r jsonb;n integer;begin
 if has_table_privilege('authenticated','public.wrxs_prospects','select') or has_table_privilege('anon','public.wrxs_prospects','insert') then raise exception 'Browser can access cache';end if;
 if has_function_privilege('authenticated','public.wrxs_import_prospects(uuid,uuid,text[])','execute') then raise exception 'Import RPC callable by browser';end if;
 if (select count(*) from pg_class where oid in ('public.wrxs_prospects'::regclass,'public.wrxs_prospect_rate'::regclass) and relrowsecurity)<>2 then raise exception 'RLS missing';end if;
 begin perform public.wrxs_import_prospects('11111111-1111-4111-8111-111111111111','99999999-9999-4999-8999-999999999999',array['1']);raise exception 'Unauthorised import accepted';exception when raise_exception then if sqlerrm<>'Workspace write access required' then raise;end if;end;
 r:=public.wrxs_import_prospects('11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222',array['1','2','3','4']);
 if (r->>'created')::int<>1 or (r->>'existing')::int<>1 then raise exception 'Deduplication, unrevealed email or workspace boundary failed: %',r;end if;
 if (select count(*) from public.crm_companies where workspace_id='11111111-1111-4111-8111-111111111111')<>1 then raise exception 'Company duplicate';end if;
 update public.crm_contacts set first_name='Manually edited' where workspace_id='11111111-1111-4111-8111-111111111111';
 r:=public.wrxs_import_prospects('11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222',array['1']);
 if (r->>'created')::int<>0 or (r->>'existing')::int<>1 then raise exception 'Import not idempotent';end if;
 if not exists(select 1 from public.crm_contacts where first_name='Manually edited') then raise exception 'Import overwrote manual edits';end if;
 perform public.wrxs_cache_prospects('11111111-1111-4111-8111-111111111111','[{"person_id":"1","first_name":"Alex","company":"New Employer","company_url":"https://new.invalid"}]'::jsonb);
 if exists(select 1 from public.wrxs_prospects where person_id='1' and (email is not null or revealed_at is not null)) then raise exception 'Former employer email reused';end if;
 update public.wrxs_prospects set revealed_at=null,email=null where person_id='3';
 select count(*) into n from public.wrxs_claim_prospect('11111111-1111-4111-8111-111111111111','3',gen_random_uuid());if n<>1 then raise exception 'Lease failed';end if;
 select count(*) into n from public.wrxs_claim_prospect('11111111-1111-4111-8111-111111111111','3',gen_random_uuid());if n<>0 then raise exception 'Concurrent claim accepted';end if;
 for n in 1..60 loop if not public.wrxs_prospect_allow_request('11111111-1111-4111-8111-111111111111') then raise exception 'Rate limited too early';end if;end loop;
 if public.wrxs_prospect_allow_request('11111111-1111-4111-8111-111111111111') then raise exception 'Rate limit not enforced';end if;
end $$;
reset role;
rollback;
select 'PASS: workspace isolation, service-only grants/RLS, contact/company deduplication, import retry/manual edits, email restrictions, exclusive lease, rate limit' result;
