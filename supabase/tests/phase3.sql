begin;
create extension if not exists pgtap;

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('70000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','phase3a@example.test','',now(),'{}','{}',now(),now()),
  ('70000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','phase3b@example.test','',now(),'{}','{}',now(),now())
on conflict do nothing;

insert into profiles (id, tz) values
  ('70000000-0000-4000-8000-000000000001', 'Asia/Dhaka'),
  ('70000000-0000-4000-8000-000000000002', 'UTC')
on conflict do nothing;
update profiles
set tz = 'Asia/Dhaka'
where id = '70000000-0000-4000-8000-000000000001';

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
  ('71000000-0000-4000-8000-000000000001', (now() at time zone 'Asia/Dhaka')::date, 1, 'phase3-1A', 'pending'),
  ('71000000-0000-4000-8000-000000000001', (now() at time zone 'Asia/Dhaka')::date, 2, 'phase3-1C', 'unavailable'),
  ('71000000-0000-4000-8000-000000000001', (now() at time zone 'Asia/Dhaka')::date, 3, 'phase3-1B', 'pending'),
  ('71000000-0000-4000-8000-000000000001', (now() at time zone 'Asia/Dhaka')::date - 1, 1, 'phase3-1A', 'pending'),
  ('71000000-0000-4000-8000-000000000002', (now() at time zone 'UTC')::date, 1, '2A', 'pending')
on conflict do nothing;
insert into public.problems (
  platform, problem_key, name, tags, canonical_key
)
values
  ('codeforces', 'phase3-1A', 'Theatre Square', '{}', 'phase3-shared-problem'),
  ('codeforces', 'phase3-1B', 'Theatre Square twin', '{}', 'phase3-shared-problem'),
  ('codeforces', 'phase3-1C', 'Fixture unavailable', '{}', 'phase3-unavailable-problem')
on conflict (platform, problem_key) do update
set canonical_key = excluded.canonical_key;
insert into solves (handle_id, problem_key, first_ac_at)
values
  (
    '71000000-0000-4000-8000-000000000001',
    'phase3-1A',
    ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '10 minutes'
  ),
  (
    '71000000-0000-4000-8000-000000000001',
    'phase3-1B',
    ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '20 minutes'
  ),
  (
    '71000000-0000-4000-8000-000000000001',
    'phase3-1C',
    (((now() at time zone 'Asia/Dhaka')::date - 1)::timestamp at time zone 'Asia/Dhaka') + interval '10 minutes'
  )
on conflict (handle_id, problem_key) do update
set first_ac_at = excluded.first_ac_at;
insert into submissions (handle_id, external_id, problem_key, verdict, submitted_at)
values
  (
    '71000000-0000-4000-8000-000000000001',
    71001,
    'phase3-1A',
    'AC',
    ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '1 hour'
  ),
  (
    '71000000-0000-4000-8000-000000000001',
    71002,
    'phase3-1B',
    'AC',
    ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '2 hours'
  ),
  (
    '71000000-0000-4000-8000-000000000001',
    71003,
    'phase3-1C',
    'AC',
    ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '3 hours'
  )
on conflict (handle_id, external_id) do nothing;
insert into streaks (user_id, current, longest, last_active_day)
values (
  '70000000-0000-4000-8000-000000000001',
  5,
  7,
  (now() at time zone 'Asia/Dhaka')::date - 2
)
on conflict (user_id) do update
set current = excluded.current,
    longest = excluded.longest,
    last_active_day = excluded.last_active_day;
insert into ladder_state (handle_id, mode)
values
  ('71000000-0000-4000-8000-000000000001', 'normal'),
  ('71000000-0000-4000-8000-000000000002', 'normal')
on conflict do nothing;
select enqueue_phase3_ladders();
reset role;

select plan(36);

set local role service_role;
select mark_ladder_completions(
  '71000000-0000-4000-8000-000000000001',
  jsonb_build_array(
    jsonb_build_object(
      'day', (now() at time zone 'Asia/Dhaka')::date,
      'slot', 1,
      'solved_at', ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '1 hour'
    ),
    jsonb_build_object(
      'day', (now() at time zone 'Asia/Dhaka')::date,
      'slot', 3,
      'solved_at', ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '1 hour'
    ),
    jsonb_build_object(
      'day', (now() at time zone 'Asia/Dhaka')::date - 1,
      'slot', 1,
      'solved_at', ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '1 hour'
    )
  )
);
select is(
  (select status from daily_ladders
   where handle_id = '71000000-0000-4000-8000-000000000001'
     and day = (now() at time zone 'Asia/Dhaka')::date
     and slot = 1),
  'solved',
  'worker completion marks a matching same-day AC as solved'
);
select is(
  (select status from daily_ladders
   where handle_id = '71000000-0000-4000-8000-000000000001'
     and day = (now() at time zone 'Asia/Dhaka')::date
     and slot = 3),
  'solved',
  'worker completion matches a canonical twin'
);
select is(
  (select solved_at from daily_ladders
   where handle_id = '71000000-0000-4000-8000-000000000001'
     and day = (now() at time zone 'Asia/Dhaka')::date
     and slot = 1),
  ((now() at time zone 'Asia/Dhaka')::date::timestamp at time zone 'Asia/Dhaka') + interval '1 hour',
  'worker completion stores the earliest qualifying AC'
);
select is(
  (select status from daily_ladders
   where handle_id = '71000000-0000-4000-8000-000000000001'
     and day = (now() at time zone 'Asia/Dhaka')::date
     and slot = 2),
  'unavailable',
  'worker completion leaves unavailable slots unchanged'
);
select is(
  (select status from daily_ladders
   where handle_id = '71000000-0000-4000-8000-000000000001'
     and day = (now() at time zone 'Asia/Dhaka')::date - 1
     and slot = 1),
  'pending',
  'an AC outside the previous ladder day does not complete it'
);
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '70000000-0000-4000-8000-000000000001', true);
select is(
  (request_ladder('71000000-0000-4000-8000-000000000001')->>'ready')::boolean,
  true,
  'request_ladder reports an existing ladder as ready'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'solved_today')::integer,
  1,
  'get_today_summary counts distinct canonical first ACs in the profile local day'
);
select is(
  get_today_summary('71000000-0000-4000-8000-000000000001')->>'tz',
  'Asia/Dhaka',
  'get_today_summary returns the profile timezone'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'ladder_solved')::integer,
  2,
  'get_today_summary returns solved ladder slots'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'ladder_total')::integer,
  3,
  'get_today_summary returns the three-slot ladder total'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'streak_effective')::integer,
  0,
  'get_today_summary expires a streak after a two-day gap'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'streak_longest')::integer,
  7,
  'get_today_summary returns the longest streak'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'sync_queued')::boolean,
  false,
  'get_today_summary reports no active sync job'
);
select is(
  get_today_summary('71000000-0000-4000-8000-000000000001')->>'sync_job_status',
  null::text,
  'get_today_summary reports no active job status'
);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'next_local_midnight')::timestamptz,
  (((now() at time zone 'Asia/Dhaka')::date + 1)::timestamp at time zone 'Asia/Dhaka'),
  'get_today_summary returns the next profile-local midnight'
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
select is((select count(*)::int from daily_ladders), 4, 'verified owner reads only verified ladder rows');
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
  $$update daily_ladders set status = 'solved' where handle_id = '71000000-0000-4000-8000-000000000001' and slot = 2$$,
  '42501',
  null,
  'client cannot mark a ladder slot solved'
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
  $$select request_ladder('71000000-0000-4000-8000-000000000003')$$,
  'P0001',
  'handle_not_verified',
  'another user cannot request the verified owner ladder'
);
select is(
  (select count(*)::int from daily_ladders where handle_id = '71000000-0000-4000-8000-000000000001' and day = (now() at time zone 'Asia/Dhaka')::date and slot = 1),
  1,
  'daily_ladders enforces unique handle, day, and slot'
);
reset role;

set local role service_role;
update streaks
set last_active_day = (now() at time zone 'Asia/Dhaka')::date - 1
where user_id = '70000000-0000-4000-8000-000000000001';
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '70000000-0000-4000-8000-000000000001', true);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'streak_effective')::integer,
  5,
  'get_today_summary keeps a streak alive through yesterday'
);
reset role;

set local role service_role;
update streaks
set last_active_day = (now() at time zone 'Asia/Dhaka')::date
where user_id = '70000000-0000-4000-8000-000000000001';
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub', '70000000-0000-4000-8000-000000000001', true);
select is(
  (get_today_summary('71000000-0000-4000-8000-000000000001')->>'streak_effective')::integer,
  5,
  'get_today_summary keeps a streak alive through today'
);
reset role;

set local role service_role;
select throws_ok(
  $$insert into daily_ladders (handle_id, day, slot, problem_key, status) values ('71000000-0000-4000-8000-000000000001', (now() at time zone 'Asia/Dhaka')::date, 1, 'duplicate', 'pending')$$,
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
