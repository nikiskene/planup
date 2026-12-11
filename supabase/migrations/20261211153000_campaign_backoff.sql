begin;
alter table public.wrxs_campaign_deliveries add column attempts int not null default 1;
create or replace function public.wrxs_campaign_claim(p_mailbox uuid,p_lease uuid) returns jsonb language plpgsql security definer set search_path='' as $$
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
 select * into d from public.wrxs_campaign_deliveries where recipient_id=r.id and step=r.step for update;
 if d.id is not null then
  if d.status='failed' and d.error_code='microsoft_rate_limited' and d.attempts<5 then
   update public.wrxs_campaign_deliveries set status='submitting',created_at=now(),attempts=attempts+1,error_code=null where id=d.id returning * into d;
   return jsonb_build_object('campaign',to_jsonb(c),'recipient',to_jsonb(r),'delivery',to_jsonb(d));
  end if;
  return null;
 end if;
 insert into public.wrxs_campaign_deliveries(campaign_id,recipient_id,step,status,message_id)values(c.id,r.id,r.step,'submitting','wrxs-'||gen_random_uuid()::text||'@wrxs.cc')returning * into d;
 return jsonb_build_object('campaign',to_jsonb(c),'recipient',to_jsonb(r),'delivery',to_jsonb(d));
end $$;

create function public.wrxs_campaign_backoff(p_delivery uuid,p_seconds int)returns void language plpgsql security definer set search_path='' as $$
declare d public.wrxs_campaign_deliveries%rowtype;
begin
 select * into d from public.wrxs_campaign_deliveries where id=p_delivery and status='submitting' for update;
 if d.id is null then return;end if;
 if d.attempts>=5 then perform public.wrxs_campaign_finish(d.id,'failed',null,null,'microsoft_rate_limited');return;end if;
 update public.wrxs_campaign_deliveries set status='failed',error_code='microsoft_rate_limited'where id=d.id;
 update public.wrxs_campaign_recipients set next_at=now()+make_interval(secs=>greatest(60,least(p_seconds,86400))),error_code='microsoft_rate_limited'where id=d.recipient_id and status='active';
end $$;
revoke all on function public.wrxs_campaign_backoff(uuid,int)from public,anon,authenticated;
grant execute on function public.wrxs_campaign_backoff(uuid,int)to service_role;

create function public.wrxs_campaign_signals(p_mailbox uuid,p_signals jsonb)returns void language plpgsql security definer set search_path='' as $$
declare signal jsonb;
begin
 if jsonb_typeof(p_signals)is distinct from 'array'or jsonb_array_length(p_signals)>1000 then raise exception 'Invalid signal batch';end if;
 for signal in select value from jsonb_array_elements(p_signals)order by value->>'time'loop
  perform public.wrxs_campaign_signal(p_mailbox,signal->>'email',signal->>'kind',(signal->>'time')::timestamptz);
 end loop;
end $$;
revoke all on function public.wrxs_campaign_signals(uuid,jsonb)from public,anon,authenticated;
grant execute on function public.wrxs_campaign_signals(uuid,jsonb)to service_role;
commit;
