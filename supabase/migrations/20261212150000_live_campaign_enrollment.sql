begin;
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
 return n;
end $$;

commit;
