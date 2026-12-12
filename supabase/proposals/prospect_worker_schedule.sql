-- Reuses the existing private scheduler credential; no secret values in SQL or logs.
select cron.schedule('wrxs-prospect-worker','* * * * *',$job$
 select net.http_post(
  url:='https://zvdraynveyfktpfmoetv.supabase.co/functions/v1/wrxs-prospect-worker',
  headers:=jsonb_build_object('Content-Type','application/json','x-wrxs-worker',(select decrypted_secret from vault.decrypted_secrets where name='wrxs_campaign_worker_secret')),
  body:='{"source":"cron"}'::jsonb,timeout_milliseconds:=90000
 );
$job$);
