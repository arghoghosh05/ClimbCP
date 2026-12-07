begin;
create extension if not exists pgtap;

do $$
begin
  if not exists (select 1 from auth.users where id = '00000000-0000-4000-8000-000000000001') then
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (
      '00000000-0000-4000-8000-000000000001',
      '00000000-0000-0000-0000-000000000000',
      'authenticated',
      'authenticated',
      'a@example.test',
      '',
      now(),
      '{}',
      '{}',
      now(),
      now()
    );
  end if;
  if not exists (select 1 from auth.users where id = '00000000-0000-4000-8000-000000000002') then
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values (
      '00000000-0000-4000-8000-000000000002',
      '00000000-0000-0000-0000-000000000000',
      'authenticated',
      'authenticated',
      'b@example.test',
      '',
      now(),
      '{}',
      '{}',
      now(),
      now()
    );
  end if;
end;
$$;

insert into profiles (id, tz) values
  ('00000000-0000-4000-8000-000000000001', 'UTC'),
  ('00000000-0000-4000-8000-000000000002', 'UTC');

insert into handles (id, user_id, platform, handle, status)
values (
  '10000000-0000-4000-8000-000000000001',
  '00000000-0000-4000-8000-000000000001',
  'codeforces',
  'UserA',
  'unverified'
);

select plan(14);

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);

select is(
  (select count(*)::int from handles where handle_key = 'usera'),
  0,
  'user B cannot select user A private handle'
);

select throws_ok(
  $$insert into handles (user_id, platform, handle, status)
    values ('00000000-0000-4000-8000-000000000002', 'codeforces', 'BadVerified', 'verified')$$,
  '42501',
  null,
  'client cannot insert a verified handle'
);

select throws_ok(
  $$update handles set status = 'verified'
    where id = '10000000-0000-4000-8000-000000000001'$$,
  '42501',
  null,
  'client cannot update handles'
);

select is((select count(*)::int from submissions), 0, 'unverified handle yields zero submissions');
select is((select count(*)::int from solves), 0, 'unverified handle yields zero solves');
select is((select count(*)::int from tag_scores), 0, 'unverified handle yields zero tag_scores');
select is((select count(*)::int from daily_ladders), 0, 'unverified handle yields zero daily_ladders');
select is((select count(*)::int from ladder_state), 0, 'unverified handle yields zero ladder_state');
select is((select count(*)::int from ai_insights), 0, 'unverified handle yields zero ai_insights');

select throws_ok(
  $$insert into public_handle_stats (platform, handle_key, handle, fetched_at)
    values ('codeforces', 'forged', 'forged', now())$$,
  '42501',
  null,
  'client cannot insert public_handle_stats'
);

select throws_ok(
  $$insert into problems (platform, problem_key, name, canonical_key)
    values ('codeforces', 'X1', 'Forged', 'forged')$$,
  '42501',
  null,
  'client cannot insert problems'
);

set local role service_role;
update rate_limiter set next_allowed_at = now() where host = 'codeforces';

select ok(
  (select s2 > s1
   from (select acquire_slot('codeforces', 8000) s1,
                acquire_slot('codeforces', 8000) s2) slots),
  'two concurrent-style slots are strictly increasing'
);

select ok(
  (select s2 - s1 >= interval '2.1 seconds'
   from (select acquire_slot('codeforces', 8000) s1,
                acquire_slot('codeforces', 8000) s2) slots),
  'slots are 2.1 seconds apart'
);

update rate_limiter set next_allowed_at = now() + interval '1 minute' where host = 'codeforces';
select is(acquire_slot('codeforces', 100), null::timestamptz, 'wait over max_wait_ms returns null');

select * from finish();
rollback;
