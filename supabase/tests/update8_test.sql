-- Update 8: only a super admin approves sign-ups. Runs after permissions_test (same database).
\set ON_ERROR_STOP 0
\pset footer off
create or replace function pg_temp.as_user(u text) returns void language plpgsql as $$
begin perform set_config('request.jwt.claim.sub', u, false); execute 'set role authenticated'; end $$;
create table if not exists pg_temp.r8 (name text, ok boolean);
grant all on pg_temp.r8 to authenticated;
create or replace function pg_temp.c8(name text, stmt text, expect_error boolean) returns void language plpgsql as $$
declare failed boolean := false; msg text;
begin
  begin execute stmt; exception when others then failed := true; msg := sqlerrm; end;
  insert into pg_temp.r8 values (name, failed = expect_error);
  raise notice '% % %', case when failed = expect_error then 'PASS' else 'FAIL' end, name, coalesce('('||msg||')','');
end $$;

-- An admin (not super) and two new sign-ups.
insert into public.invitations (email, role) values ('boss@abet.test','admin') on conflict do nothing;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a1','boss@abet.test','{"full_name":"Hasan"}'),
  ('00000000-0000-0000-0000-0000000000a2','someone@example.com','{"full_name":"Someone"}'),
  ('00000000-0000-0000-0000-0000000000a3','fake@example.com','{"full_name":"Fake"}');
select pg_temp.c8('invited admin still waits for approval', $q$ do $d$ begin if (select role::text||active::text from public.profiles where id='00000000-0000-0000-0000-0000000000a1') <> 'adminfalse' then raise exception 'wrong'; end if; end $d$ $q$, false);
select pg_temp.c8('sign-up shows in activity as waiting', $q$ do $d$ begin if not exists (select 1 from public.activity where actor_id='00000000-0000-0000-0000-0000000000a2' and kind='signup' and message like '%super admin%') then raise exception 'missing'; end if; end $d$ $q$, false);

select pg_temp.as_user('00000000-0000-0000-0000-000000000001');
select pg_temp.c8('super admin sees pending list with emails', $q$ do $d$ begin if (select count(*) from public.pending_signups() where email like '%@%') < 3 then raise exception 'missing'; end if; end $d$ $q$, false);
select pg_temp.c8('super admin approves the invited admin', $q$ select public.approve_member('00000000-0000-0000-0000-0000000000a1','admin') $q$, false);
reset role;

select pg_temp.as_user('00000000-0000-0000-0000-0000000000a1');
select pg_temp.c8('admin sees pending list', $q$ do $d$ begin if (select count(*) from public.pending_signups()) < 1 then raise exception 'empty'; end if; end $d$ $q$, false);
select pg_temp.c8('admin cannot approve via RPC', $q$ select public.approve_member('00000000-0000-0000-0000-0000000000a2','viewer') $q$, true);
select pg_temp.c8('admin cannot approve by editing profile', $q$ update public.profiles set active=true where id='00000000-0000-0000-0000-0000000000a2' $q$, true);
select pg_temp.c8('admin cannot decline', $q$ select public.decline_member('00000000-0000-0000-0000-0000000000a3') $q$, true);
reset role;

select pg_temp.as_user('00000000-0000-0000-0000-0000000000a2');
select pg_temp.c8('pending user sees no pending list', $q$ do $d$ begin if (select count(*) from public.pending_signups()) <> 0 then raise exception 'leak'; end if; end $d$ $q$, false);
select pg_temp.c8('pending user cannot approve self', $q$ select public.approve_member('00000000-0000-0000-0000-0000000000a2','admin') $q$, true);
reset role;

select pg_temp.as_user('00000000-0000-0000-0000-000000000001');
select pg_temp.c8('super admin declines a fake sign-up', $q$ select public.decline_member('00000000-0000-0000-0000-0000000000a3') $q$, false);
select pg_temp.c8('cannot decline an active member', $q$ select public.decline_member('00000000-0000-0000-0000-000000000002') $q$, true);
select pg_temp.c8('super admin approves with a chosen role', $q$ select public.approve_member('00000000-0000-0000-0000-0000000000a2','graphic_designer') $q$, false);
reset role;
select pg_temp.c8('declined account is gone', $q$ do $d$ begin if exists (select 1 from auth.users where id='00000000-0000-0000-0000-0000000000a3') then raise exception 'still there'; end if; end $d$ $q$, false);
select pg_temp.c8('approved person has chosen role', $q$ do $d$ begin if (select role::text||active::text from public.profiles where id='00000000-0000-0000-0000-0000000000a2') <> 'graphic_designertrue' then raise exception 'wrong'; end if; end $d$ $q$, false);

select case when bool_and(ok) then 'Update 8 tests passed' else 'Update 8 tests FAILED' end from pg_temp.r8;

-- Update 9: preview copies and the 500 MB limit.
select pg_temp.c8('bucket allows 500 MB files', $q$ do $d$ begin if (select file_size_limit from storage.buckets where id='content') <> 524288000 then raise exception 'wrong'; end if; end $d$ $q$, false);
select pg_temp.c8('assets have a preview column', $q$ select preview_path, preview_size_bytes from public.assets limit 1 $q$, false);
select case when bool_and(ok) then 'Update 9 tests passed' else 'Update 9 tests FAILED' end from pg_temp.r8;
