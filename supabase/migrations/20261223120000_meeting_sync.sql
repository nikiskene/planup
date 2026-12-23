begin;
create table public.wrxs_meetings (
 id uuid primary key,
 workspace_id uuid not null references public.workspaces(id) on delete cascade,
 created_by uuid not null references auth.users(id) on delete cascade,
 document jsonb not null,
 audio_path text,
 revision bigint not null default 1,
 updated_at timestamptz not null default now(),
 check (jsonb_typeof(document)='object' and octet_length(document::text)<4000000)
);
alter table public.wrxs_meetings enable row level security;
revoke all on public.wrxs_meetings from anon, authenticated;
grant select on public.wrxs_meetings to authenticated;
create policy meeting_owner_read on public.wrxs_meetings for select to authenticated
 using (created_by=auth.uid() and public.wrxs_can(workspace_id,'read'));
create or replace function public.wrxs_save_meeting(p_workspace uuid,p_id uuid,p_expected bigint,p_document jsonb,p_audio_path text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare item public.wrxs_meetings; result public.wrxs_meetings;
begin
 if auth.uid() is null or not public.wrxs_can(p_workspace,'write') then raise exception 'meeting_access_denied' using errcode='42501'; end if;
 if p_expected is null or p_expected<0 or jsonb_typeof(p_document) is distinct from 'object' or (p_document->>'id')::uuid is distinct from p_id
 or jsonb_typeof(p_document->'lines') is distinct from 'array' or jsonb_typeof(p_document->'speakerNames') is distinct from 'object'
 or octet_length(p_document::text)>=4000000 then raise exception 'invalid_meeting'; end if;
 if p_audio_path is not null and p_audio_path<>auth.uid()::text||'/'||p_workspace::text||'/'||p_id::text||'.m4a' then raise exception 'invalid_audio_path'; end if;
 -- Serialize first creation and updates, including an uncertain first-save retry.
 perform pg_advisory_xact_lock(hashtextextended(p_id::text,0));
 select * into item from public.wrxs_meetings where id=p_id for update;
 if found then
   if item.created_by<>auth.uid() or item.workspace_id<>p_workspace then raise exception 'meeting_access_denied' using errcode='42501'; end if;
   if item.revision<>p_expected then raise exception 'meeting_conflict'; end if;
   update public.wrxs_meetings set document=p_document, audio_path=coalesce(p_audio_path,item.audio_path),revision=item.revision+1,updated_at=now()
    where id=p_id returning * into result;
 else
   if p_expected<>0 then raise exception 'meeting_conflict'; end if;
   insert into public.wrxs_meetings(id,workspace_id,created_by,document,audio_path)
    values(p_id,p_workspace,auth.uid(),p_document,p_audio_path) returning * into result;
 end if;
 return to_jsonb(result);
end $$;
revoke all on function public.wrxs_save_meeting(uuid,uuid,bigint,jsonb,text) from public,anon;
grant execute on function public.wrxs_save_meeting(uuid,uuid,bigint,jsonb,text) to authenticated;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('wrxs-meetings','wrxs-meetings',false,157286400,array['audio/mp4','audio/x-m4a']) on conflict(id) do nothing;
create policy meeting_audio_owner_read on storage.objects for select to authenticated using
 (bucket_id='wrxs-meetings' and split_part(name,'/',1)=auth.uid()::text and exists
  (select 1 from public.workspace_members m where m.workspace_id::text=split_part(name,'/',2) and m.user_id=auth.uid() and public.wrxs_can(m.workspace_id,'read')));
create policy meeting_audio_owner_insert on storage.objects for insert to authenticated with check
 (bucket_id='wrxs-meetings' and split_part(name,'/',1)=auth.uid()::text and exists
  (select 1 from public.workspace_members m where m.workspace_id::text=split_part(name,'/',2) and m.user_id=auth.uid() and public.wrxs_can(m.workspace_id,'write')));
create policy meeting_audio_owner_update on storage.objects for update to authenticated using
 (bucket_id='wrxs-meetings' and split_part(name,'/',1)=auth.uid()::text and exists
  (select 1 from public.workspace_members m where m.workspace_id::text=split_part(name,'/',2) and m.user_id=auth.uid() and public.wrxs_can(m.workspace_id,'write')))
 with check(bucket_id='wrxs-meetings' and split_part(name,'/',1)=auth.uid()::text and exists
  (select 1 from public.workspace_members m where m.workspace_id::text=split_part(name,'/',2) and m.user_id=auth.uid() and public.wrxs_can(m.workspace_id,'write')));
-- Rate limit summary generation per meeting without changing the editable document revision.
alter table public.wrxs_meetings add column summary_requested_at timestamptz;
create or replace function public.wrxs_claim_meeting_summary(p_id uuid,p_revision bigint)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 update public.wrxs_meetings set summary_requested_at=now()
 where id=p_id and created_by=auth.uid() and public.wrxs_can(workspace_id,'write')
 and revision=p_revision and (summary_requested_at is null or summary_requested_at<now()-interval '60 seconds');
 return found;
end $$;
revoke all on function public.wrxs_claim_meeting_summary(uuid,bigint) from public,anon;
grant execute on function public.wrxs_claim_meeting_summary(uuid,bigint) to authenticated;

commit;
