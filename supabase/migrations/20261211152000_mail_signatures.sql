begin;
alter table public.wrxs_mailboxes add column signature_html text not null default '';
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('wrxs-mail-signatures','wrxs-mail-signatures',true,2097152,array['image/png','image/jpeg','image/webp','image/gif'])on conflict(id)do nothing;
create policy wrxs_signature_upload on storage.objects for insert to authenticated
 with check(bucket_id='wrxs-mail-signatures'and (storage.foldername(name))[1]=auth.uid()::text);
create policy wrxs_signature_delete on storage.objects for delete to authenticated
 using(bucket_id='wrxs-mail-signatures'and (storage.foldername(name))[1]=auth.uid()::text);
commit;
