-- Transactional fixtures only: no HTTP calls, emails or provider records used.
begin;
do $$
declare w uuid:=gen_random_uuid();u uuid:=gen_random_uuid();t uuid:=gen_random_uuid();j uuid:=gen_random_uuid();l uuid:=gen_random_uuid();c uuid;r jsonb;n integer;
begin
 insert into auth.users(id)values(u);
 insert into public.workspaces(id,name,created_by)values(w,'Agent QA',u);
 insert into public.workspace_members(workspace_id,user_id,role)values(w,u,'owner');
 insert into public.crm_lead_statuses(workspace_id,key,name)values(w,'qa_new','QA new'),(w,'qa_connected','QA connected');
 insert into public.crm_tags(id,workspace_id,created_by,name)values(t,w,u,'Agent QA');
 insert into public.wrxs_prospect_jobs(id,workspace_id,created_by,name,filters,tag_id,target,search_daily,search_weekly,enrich_daily,enrich_weekly,status)values(j,w,u,'Saved ICP','{"country":["AT"]}',t,2,100,150,2,3,'running');
 -- Avoid interference from unrelated running jobs in an installed database.
 update public.wrxs_prospect_jobs set lease_id=l,lease_until=now()+interval '2 minutes'where id=j;
 if public.wrxs_prospect_job_budget(j,l,'search',100)<>100 or public.wrxs_prospect_job_budget(j,l,'search',1)<>0 then raise exception 'Daily budget failed';end if;
 update public.wrxs_prospect_jobs set status='paused'where id=j;
 if public.wrxs_prospect_job_budget(j,l,'enrich',1)<>0 then raise exception 'Paused budget accepted';end if;
 perform public.wrxs_prospect_job_finish(j,l,'Paused');
 if(select status from public.wrxs_prospect_jobs where id=j)<>'paused'then raise exception 'Pause overwritten';end if;
 update public.wrxs_prospect_jobs set status='running',lease_id=l,lease_until=now()+interval '2 minutes'where id=j;
 perform public.wrxs_cache_prospects(w,'[{"person_id":"123","first_name":"Alex","linkedin_url":"https://linkedin.com/in/agent-qa"}]');
 update public.wrxs_prospects set email='agent-qa@example.test',email_status='verified',revealed_at=now()where workspace_id=w;
 insert into public.wrxs_prospect_job_items(job_id,person_id)values(j,'123');
 r:=public.wrxs_prospect_job_import(j,l,'123');
 if(r->>'created')::integer<>1 then raise exception 'Tagged import failed';end if;
 perform public.wrxs_prospect_job_import(j,l,'123');
 if(select total_created from public.wrxs_prospect_jobs where id=j)<>1 then raise exception 'Retry counted twice';end if;
 select id into c from public.crm_contacts where workspace_id=w;
 if not exists(select 1 from public.crm_contact_tags where contact_id=c and tag_id=t)then raise exception 'Destination tag missing';end if;
 perform set_config('request.jwt.claim.sub',u::text,true);
 n:=public.wrxs_bulk_lead_status(w,array[c],'qa_connected');
 if n<>1 then raise exception 'Bulk status failed';end if;
 begin
  perform public.wrxs_bulk_lead_status(w,array[c,gen_random_uuid()],'qa_new');
  raise exception 'Expected foreign-contact rejection';
 exception when others then
  if sqlerrm='Expected foreign-contact rejection'then raise;end if;
 end;
 if(select lead_status from public.crm_contacts where id=c)<>'qa_connected'then raise exception 'Partial cross-workspace change';end if;
 if has_table_privilege('authenticated','public.wrxs_prospect_jobs','select')then raise exception 'Jobs exposed';end if;
 if has_function_privilege('authenticated','public.wrxs_prospect_job_claim(uuid,uuid[])','execute')then raise exception 'Worker claim exposed';end if;
end $$;
rollback;
