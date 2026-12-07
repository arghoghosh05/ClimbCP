begin;
create extension if not exists pgtap;

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('70000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','phase3a@example.test','',now(),'{}','{}',now(),now()),
  ('70000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','phase3b@example.test','',now(),'{}','{}',now(),now())
on conflict do nothing;

insert into profiles (id, tz) values
  ('70000000-0000-4000-8000-000000000001', 'UTC'),
  ('70000000-0000-4000-8000-000000000002', 'UTC')
on conflict do nothing;

insert into handles (id, user_id, platform, handle, status)
values
  ('71000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001', 'codeforces', 'Phase3Verified', 'verified'),
  ('71000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000001', 'codeforces', 'Phase3Unverified', 'unverified'),
  ('71000000-0000-4000-8000-000000000003', '70000000-0000-4000-8000-000000000002', 'codeforces', 'Phase3OtherUser', 'verified'),
  ('71000000-0000-4000-8000-000000000004', '70000000-0000-4000-8000-000000000001', 'codeforces', 'Phase3NeedsLadder', 'verified')
on conflict do nothing;

set local role service_role;
insert into tag_scores (handle_id, tag, status, attempts, solved, weakness)
values
  ('71000000-0000-4000-8000-000000000001', 'math', 'scored', 5, 3, 42),
  ('71000000-0000-4000-8000-000000000002', 'math', 'unexplored', 2, 0, null)
on conflict do nothing;
insert into daily_ladders (handle_id, day, slot, problem_key, status)
values
  ('71000000-0000-4000-8000-000000000001', (now() at time zone 'UTC')::date, 1, '1A', 'pending'),
  ('71000000-0000-4000-8000-000000000002', (now() at time zone 'UTC')::date, 1, '2A', 'pending')
on conflict do nothing;
insert into ladder_state (handle_id, mode)
values
  ('71000000-0000-4000-8000-000000000001', 'normal'),
  ('71000000-0000-4000-8000-000000000002', 'normal')
on conflict do nothing;
select enqueue_phase3_ladders();
reset role;

select plan(20);

set local role authenticated;
select set_config('request.jwt.claim.sub', '70000000-0000-4000-8000-000000000001', true);
select is(
  (request_ladder('71000000-0000-4000-8000-000000000001')->>'ready')::boolean,
  true,
  'request_ladder reports an existing ladder as ready'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'solved_today')::integer,
  0,
  'get_today_summary returns the verified owner local-day count'
);
select throws_ok(
  $$select get_today_summary('71000000-0000-4000-8000-000000000002')$$,
  'P0001',
  'handle_not_verified',
  'get_today_summary rejects unverified handles'
);
select throws_ok(
  $$select get_today_summary('71000000-0000-4000-8000-000000000003')$$,
  'P0001',
  'handle_not_verified',
  'get_today_summary rejects another owner'
);
select request_ladder('71000000-0000-4000-8000-000000000004');
select request_ladder('71000000-0000-4000-8000-000000000004');
reset role;
set local role service_role;
select is(
  (select count(*)::int from jobs
   where type = 'engine'
     and payload->>'handle_id' = '71000000-0000-4000-8000-000000000004'
     and status in ('queued', 'running')),
  1,
  'request_ladder deduplicates its engine job'
);
select is(
  (select count(*)::int from jobs
   where type = 'ladder'
     and payload->>'handle_id' = '71000000-0000-4000-8000-000000000004'
     and status in ('queued', 'running')),
  1,
  'request_ladder deduplicates its ladder job'
);
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '70000000-0000-4000-8000-000000000001', true);
select is((select count(*)::int from tag_scores), 1, 'verified owner reads only verified tag scores');
select is((select count(*)::int from daily_ladders), 1, 'verified owner reads only verified ladder rows');
select is((select count(*)::int from ladder_state), 1, 'verified owner reads only verified ladder state');
select throws_ok(
  $$insert into tag_scores (handle_id, tag, status) values ('71000000-0000-4000-8000-000000000001', 'forged', 'unexplored')$$,
  '42501',
  null,
  'client cannot write tag_scores'
);
select throws_ok(
  $$insert into daily_ladders (handle_id, day, slot, status) values ('71000000-0000-4000-8000-000000000001', current_date, 2, 'pending')$$,
  '42501',
  null,
  'client cannot write daily_ladders'
);
select throws_ok(
  $$insert into ladder_state (handle_id, mode) values ('71000000-0000-4000-8000-000000000001', 'normal')$$,
  '42501',
  null,
  'client cannot write ladder_state'
);
select throws_ok(
  $$select request_ladder('71000000-0000-4000-8000-000000000002')$$,
  'P0001',
  'handle_not_verified',
  'unverified owner cannot request a ladder'
);
select throws_ok(
  $$select request_ladder('71000000-0000-4000-8000-000000000001')$$,
  'P0001',
  'handle_not_verified',
  'another user cannot request the verified owner ladder'
);
select is(
  (select count(*)::int from daily_ladders where handle_id = '71000000-0000-4000-8000-000000000001' and day = (now() at time zone 'UTC')::date and slot = 1),
  1,
  'daily_ladders enforces unique handle, day, and slot'
);
reset role;

set local role service_role;
select throws_ok(
  $$insert into daily_ladders (handle_id, day, slot, problem_key, status) values ('71000000-0000-4000-8000-000000000001', (now() at time zone 'UTC')::date, 1, 'duplicate', 'pending')$$,
  '23505',
  null,
  'duplicate handle, day, and slot is rejected'
);
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '70000000-0000-4000-8000-000000000002', true);
select is((select count(*)::int from tag_scores), 0, 'second user cannot read private tag scores');
select is((select count(*)::int from daily_ladders), 0, 'second user cannot read private ladder rows');
select is((select count(*)::int from ladder_state), 0, 'second user cannot read private ladder state');
reset role;

select is(
  (select count(*)::int from cron.job where jobname = 'climbcp_enqueue_phase3_ladders'),
  1,
  'hourly local-time ladder cron is installed'
);

select * from finish();
rollback;
