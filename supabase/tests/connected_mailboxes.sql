-- Run only against an isolated test database with the migration installed.
begin;
insert into auth.users(id) values ('11111111-1111-4111-8111-111111111111'), ('22222222-2222-4222-8222-222222222222');
insert into public.wrxs_mailbox_oauth_states(state_hash,user_id,encrypted_verifier,expires_at) values
 ('valid','11111111-1111-4111-8111-111111111111','encrypted',now()+interval '10 minutes'),
 ('expired','11111111-1111-4111-8111-111111111111','encrypted',now()-interval '1 minute');
insert into public.wrxs_mailboxes(id,user_id,account_id,email,encrypted_cache) values
 ('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','account','test@example.invalid','encrypted');
set local role service_role;
do $$
declare n integer;
begin
 if has_table_privilege('authenticated','public.wrxs_mailboxes','select') or has_table_privilege('anon','public.wrxs_mailboxes','select') then raise exception 'Browser can read credentials'; end if;
 if has_table_privilege('authenticated','public.wrxs_mailbox_oauth_states','select') or has_table_privilege('anon','public.wrxs_mailbox_oauth_states','insert') then raise exception 'Browser can access OAuth states'; end if;
 if has_function_privilege('authenticated','public.wrxs_claim_mailbox(uuid,uuid,uuid,boolean)','execute') or has_function_privilege('anon','public.wrxs_consume_mailbox_state(text,uuid)','execute') then raise exception 'Browser can invoke privileged RPC'; end if;
 if (select count(*) from pg_class where oid in ('public.wrxs_mailboxes'::regclass,'public.wrxs_mailbox_oauth_states'::regclass) and relrowsecurity) <> 2 then raise exception 'RLS missing'; end if;
 select count(*) into n from public.wrxs_consume_mailbox_state('valid','22222222-2222-4222-8222-222222222222');
 if n <> 0 then raise exception 'Wrong user consumed state'; end if;
 select count(*) into n from public.wrxs_consume_mailbox_state('expired','11111111-1111-4111-8111-111111111111');
 if n <> 0 then raise exception 'Expired state accepted'; end if;
 select count(*) into n from public.wrxs_consume_mailbox_state('valid','11111111-1111-4111-8111-111111111111');
 if n <> 1 then raise exception 'Valid state not consumed'; end if;
 select count(*) into n from public.wrxs_consume_mailbox_state('valid','11111111-1111-4111-8111-111111111111');
 if n <> 0 then raise exception 'State replay accepted'; end if;
 select count(*) into n from public.wrxs_claim_mailbox('33333333-3333-4333-8333-333333333333','22222222-2222-4222-8222-222222222222',gen_random_uuid(),true);
 if n <> 0 then raise exception 'Wrong user claimed mailbox'; end if;
 select count(*) into n from public.wrxs_claim_mailbox('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111',gen_random_uuid(),true);
 if n <> 1 then raise exception 'Owner could not claim mailbox'; end if;
 select count(*) into n from public.wrxs_claim_mailbox('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111',gen_random_uuid(),true);
 if n <> 0 then raise exception 'Concurrent claim accepted'; end if;
 update public.wrxs_mailboxes set lease_until=null,lease_id=null;
 select count(*) into n from public.wrxs_claim_mailbox('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111',gen_random_uuid(),true);
 if n <> 0 then raise exception 'Test cooldown ignored'; end if;
 update public.wrxs_mailboxes set last_test_at=now()-interval '2 minutes';
 select count(*) into n from public.wrxs_claim_mailbox('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111',gen_random_uuid(),true);
 if n <> 1 then raise exception 'Test not available after cooldown'; end if;
 update public.wrxs_mailboxes set lease_until=null,lease_id=null,status='reconnect_required',last_test_at=null;
 select count(*) into n from public.wrxs_claim_mailbox('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111',gen_random_uuid(),false);
 if n <> 0 then raise exception 'Revoked mailbox claimed'; end if;
end;
$$;
set local role authenticated;
do $$ begin
 begin perform * from public.wrxs_mailboxes; raise exception 'Authenticated role read credentials'; exception when insufficient_privilege then null; end;
 begin perform public.wrxs_consume_mailbox_state('expired','11111111-1111-4111-8111-111111111111'); raise exception 'Authenticated role invoked RPC'; exception when insufficient_privilege then null; end;
end $$;
reset role;
rollback;
select 'PASS: RLS/grants, owner checks, one-use/expired state, exclusive leases, test cooldown, revoked mailbox' result;
