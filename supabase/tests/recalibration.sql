begin;
create extension if not exists pgtap;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values
  ('74000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','recal-a@example.test','',now(),'{}','{}',now(),now()),
  ('74000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','recal-b@example.test','',now(),'{}','{}',now(),now())
on conflict do nothing;

insert into profiles (id, tz) values
  ('74000000-0000-4000-8000-000000000001', 'UTC'),
  ('74000000-0000-4000-8000-000000000002', 'Asia/Dhaka')
on conflict (id) do update set tz = excluded.tz;

insert into handles (id, user_id, platform, handle, status)
values
  ('74100000-0000-4000-8000-000000000001','74000000-0000-4000-8000-000000000001','codeforces','RecalA','verified'),
  ('74100000-0000-4000-8000-000000000002','74000000-0000-4000-8000-000000000001','codeforces','RecalB','verified'),
  ('74100000-0000-4000-8000-000000000003','74000000-0000-4000-8000-000000000001','codeforces','RecalC','verified'),
  ('74100000-0000-4000-8000-000000000004','74000000-0000-4000-8000-000000000001','codeforces','RecalD','verified'),
  ('74100000-0000-4000-8000-000000000005','74000000-0000-4000-8000-000000000002','codeforces','RecalDhaka','verified'),
  ('74100000-0000-4000-8000-000000000006','74000000-0000-4000-8000-000000000002','codeforces','RecalDhakaBoundary','verified')
on conflict do nothing;

set local role service_role;
insert into ladder_state (handle_id, slot2_miss_streak, last_opened_day)
values
  ('74100000-0000-4000-8000-000000000001', 2, '2026-12-06'),
  ('74100000-0000-4000-8000-000000000002', 1, null),
  ('74100000-0000-4000-8000-000000000003', 0, null),
  ('74100000-0000-4000-8000-000000000004', 2, '2026-12-06'),
  ('74100000-0000-4000-8000-000000000005', 0, null),
  ('74100000-0000-4000-8000-000000000006', 0, null)
on conflict (handle_id) do update
set mode = 'normal',
    slot2_miss_streak = excluded.slot2_miss_streak,
    rating_offset = 0,
    eased_until = null,
    last_eval_day = null,
    last_opened_day = excluded.last_opened_day;

insert into daily_ladders (handle_id, day, slot, problem_key, status)
values
  ('74100000-0000-4000-8000-000000000001','2026-12-06',2,'recal-pending','pending'),
  ('74100000-0000-4000-8000-000000000004','2026-12-06',2,'recal-solved','solved'),
  ('74100000-0000-4000-8000-000000000005','2026-12-06',2,'recal-dhaka-wa','pending'),
  ('74100000-0000-4000-8000-000000000006','2026-12-06',2,'recal-dhaka-boundary','pending')
on conflict (handle_id, day, slot) do update
set status = excluded.status,
    problem_key = excluded.problem_key;

insert into submissions (handle_id, external_id, problem_key, verdict, submitted_at)
values
(
  '74100000-0000-4000-8000-000000000005',
  74005,
  'recal-dhaka-wa',
  'WA',
  '2026-12-06 17:59:59+00'
),
(
  '74100000-0000-4000-8000-000000000006',
  74006,
  'recal-dhaka-boundary',
  'WA',
  '2026-12-06 18:00:00+00'
)
on conflict (handle_id, external_id) do nothing;

reset role;
select plan(25);
set local role service_role;

select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000001',
    '2026-12-06',
    '2026-12-07 00:30:00+00'
  ),
  true,
  'an opened, unsolved slot-2 day is evaluated'
);
select is((select mode from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 'eased', 'third miss enters eased mode');
select is((select rating_offset from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), -100, 'eased mode applies minus 100 rating offset');
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 3, 'third miss is retained while eased');
select is((select eased_until from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), '2026-12-09 00:30:00+00'::timestamptz, 'eased mode lasts 48 hours');
select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000001',
    '2026-12-06',
    '2026-12-07 00:35:00+00'
  ),
  false,
  're-evaluating the same local day is a no-op'
);
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 3, 'duplicate evaluation does not increment misses');

select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000001',
    '2026-12-07',
    '2026-12-08 00:30:00+00'
  ),
  true,
  'an active eased state advances its evaluation day'
);
select is((select mode from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 'eased', 'miss streak remains eased before expiry');
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 3, 'miss streak is frozen while eased');

select apply_recalibration_for_day(
  '74100000-0000-4000-8000-000000000001',
  '2026-12-08',
  '2026-12-09 00:30:00+00'
);
select is((select mode from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 'normal', 'expired easing returns to normal');
select is((select rating_offset from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 0, 'expired easing clears the rating offset');
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000001'), 0, 'expired easing resets the miss streak');

select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000002',
    '2026-12-06',
    '2026-12-07 00:30:00+00'
  ),
  true,
  'an unengaged day is marked evaluated'
);
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000002'), 1, 'an unengaged day does not change the miss streak');

select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000005',
    '2026-12-06',
    '2026-12-06 18:30:00+00'
  ),
  true,
  'a last-second Dhaka submission engages the local day'
);
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000005'), 1, 'a WA submission with slot 2 pending increments misses');

select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000006',
    '2026-12-06',
    '2026-12-06 18:30:00+00'
  ),
  true,
  'a submission at local midnight belongs to the next Dhaka day'
);
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000006'), 0, 'a next-day submission does not engage the prior Dhaka day');

select is(
  apply_recalibration_for_day(
    '74100000-0000-4000-8000-000000000004',
    '2026-12-06',
    '2026-12-07 00:30:00+00'
  ),
  true,
  'an opened day with slot 2 solved is evaluated'
);
select is((select slot2_miss_streak::integer from ladder_state where handle_id = '74100000-0000-4000-8000-000000000004'), 0, 'a solved slot 2 resets the miss streak');

set local role authenticated;
select set_config('request.jwt.claim.sub', '74000000-0000-4000-8000-000000000001', true);
select is(
  mark_today_opened('74100000-0000-4000-8000-000000000001'),
  (now() at time zone 'UTC')::date,
  'owner open tracking records the profile-local day'
);
select is(
  get_today_summary('74100000-0000-4000-8000-000000000001')->>'ladder_mode',
  'normal',
  'summary reports normal mode after expiry'
);
set local role service_role;
update ladder_state
set mode = 'eased',
    rating_offset = -100,
    eased_until = now() + interval '1 hour'
where handle_id = '74100000-0000-4000-8000-000000000001';
reset role;
set local role authenticated;
select is(
  get_today_summary('74100000-0000-4000-8000-000000000001')->>'ladder_mode',
  'eased',
  'summary reports an active eased state'
);
select set_config('request.jwt.claim.sub', '74000000-0000-4000-8000-000000000002', true);
select throws_ok(
  $$select mark_today_opened('74100000-0000-4000-8000-000000000001')$$,
  'P0001',
  'handle_not_verified',
  'another user cannot record an open for this handle'
);

select * from finish();
rollback;
