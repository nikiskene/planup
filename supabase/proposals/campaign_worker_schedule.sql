-- Run after installing the campaign tables/functions and setting the same random
-- WRXS_CAMPAIGN_WORKER_SECRET in Edge Function secrets and Vault (name below).
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;
select cron.schedule('wrxs-campaign-worker','* * * * *',$job$
 select net.http_post(
  url:='https://zvdraynveyfktpfmoetv.supabase.co/functions/v1/wrxs-campaign-worker',
  headers:=jsonb_build_object('Content-Type','application/json','x-wrxs-worker',(select decrypted_secret from vault.decrypted_secrets where name='wrxs_campaign_worker_secret')),
  body:='{"source":"cron"}'::jsonb,timeout_milliseconds:=90000
 );
$job$);
