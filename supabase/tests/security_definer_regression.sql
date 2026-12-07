begin;
create extension if not exists pgtap;

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('60000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','secdef-a@example.test','',now(),'{}','{}',now(),now()),
  ('60000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','secdef-b@example.test','',now(),'{}','{}',now(),now())
on conflict do nothing;

insert into profiles (id, tz) values
  ('60000000-0000-4000-8000-000000000001', 'UTC'),
  ('60000000-0000-4000-8000-000000000002', 'UTC')
on conflict do nothing;

insert into handles (id, user_id, platform, handle, status)
values
  ('61000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001', 'codeforces', 'SecDefTransfer', 'verified'),
  ('61000000-0000-4000-8000-000000000002', '60000000-0000-4000-8000-000000000002', 'codeforces', 'SecDefTransfer', 'unverified'),
  ('61000000-0000-4000-8000-000000000003', '60000000-0000-4000-8000-000000000001', 'codeforces', 'SecDefSync', 'verified'),
  ('61000000-0000-4000-8000-000000000004', '60000000-0000-4000-8000-000000000001', 'codeforces', 'SecDefPurge', 'verified')
on conflict do nothing;

insert into verification_challenges (id, handle_id, code, method, expires_at)
values (
  '62000000-0000-4000-8000-000000000001',
  '61000000-0000-4000-8000-000000000002',
  'CLIMB-SECDEF',
  'profile_field',
  now() + interval '5 minutes'
)
on conflict do nothing;

insert into submissions (handle_id, external_id, problem_key, verdict, submitted_at)
values ('61000000-0000-4000-8000-000000000001', 60001, '1A', 'AC', now())
on conflict do nothing;
insert into solves (handle_id, problem_key)
values ('61000000-0000-4000-8000-000000000001', '1A')
on conflict do nothing;
insert into tag_scores (handle_id, tag, status)
values ('61000000-0000-4000-8000-000000000001', 'secdef', 'unexplored')
on conflict do nothing;
insert into sync_state (handle_id, last_external_id, last_synced_at, last_error)
values
  ('61000000-0000-4000-8000-000000000001', 60001, now(), 'old error'),
  ('61000000-0000-4000-8000-000000000003', 60002, now(), null)
on conflict (handle_id) do update
set last_synced_at = excluded.last_synced_at,
    last_error = excluded.last_error;

insert into jobs (type, payload, priority, run_after, status, locked_at)
values
  ('secdef_probe', '{"handle_id":"61000000-0000-4000-8000-000000000003"}', 1, now(), 'queued', null),
  ('secdef_reaper_probe', '{"handle_id":"61000000-0000-4000-8000-000000000003"}', 1, now(), 'running', now() - interval '11 minutes')
on conflict do nothing;

select plan(13);

set local role service_role;
update rate_limiter set next_allowed_at = now() where host = 'codeforces';
select acquire_slot('codeforces', 8000);
select enqueue_job(
  'secdef_enqueue_probe',
  '{"handle_id":"61000000-0000-4000-8000-000000000003"}',
  1::smallint,
  now()
);
select * from claim_jobs(10);
select fail_job(
  (select id from jobs where type = 'secdef_probe' limit 1),
  'regression probe'
);
select reap_stale_jobs();
select purge_private_data('61000000-0000-4000-8000-000000000001');
select enqueue_phase2_syncs();
select enqueue_phase2_streaks();
select is(
  replace_engine_results('61000000-0000-4000-8000-000000000003', '[]'::jsonb, '[]'::jsonb),
  true,
  'replace_engine_results executes atomically for a verified handle'
);
select is(
  insert_daily_ladder(
    '61000000-0000-4000-8000-000000000003',
    current_date + 1,
    '[{"slot":1,"problem_key":null,"target_tag":null,"tag2":null,"rating_lo":800,"rating_hi":900,"justification":"fixture","status":"unavailable"},{"slot":2,"problem_key":null,"target_tag":null,"tag2":null,"rating_lo":800,"rating_hi":900,"justification":"fixture","status":"unavailable"},{"slot":3,"problem_key":null,"target_tag":null,"tag2":null,"rating_lo":800,"rating_hi":900,"justification":"fixture","status":"unavailable"}]'::jsonb
  ),
  true,
  'insert_daily_ladder executes and inserts a complete day'
);
select is(
  (select count(*)::int from daily_ladders where handle_id = '61000000-0000-4000-8000-000000000003' and day = current_date + 1),
  3,
  'insert_daily_ladder writes exactly three slots'
);
select claim_verified_handle(
  '61000000-0000-4000-8000-000000000002',
  '62000000-0000-4000-8000-000000000001'
);
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '60000000-0000-4000-8000-000000000001', true);
select is_verified_owner('61000000-0000-4000-8000-000000000003');
select request_sync('61000000-0000-4000-8000-000000000003');
select get_sync_status('61000000-0000-4000-8000-000000000003');
select touch_last_seen();
select purge_verified_handle('61000000-0000-4000-8000-000000000004');
reset role;

select is(
  (select status from handles where id = '61000000-0000-4000-8000-000000000002'),
  'verified',
  'claim_verified_handle executes and verifies the challenge owner'
);
select is(
  (select count(*)::int from submissions where handle_id = '61000000-0000-4000-8000-000000000001'),
  0,
  'claim transfer and purge_private_data execute and purge old submissions'
);
select is(
  (select last_external_id from sync_state where handle_id = '61000000-0000-4000-8000-000000000001'),
  0::bigint,
  'purge_private_data resets sync state'
);
select is(
  (select status from jobs where type = 'secdef_probe' limit 1),
  'queued',
  'fail_job executes for a claimed job'
);
select is(
  (select attempts from jobs where type = 'secdef_probe' limit 1),
  1::smallint,
  'fail_job increments attempts'
);
select is(
  (select status from jobs where type = 'secdef_reaper_probe' limit 1),
  'queued',
  'reap_stale_jobs requeues stale jobs'
);
select is(
  (select count(*)::int from jobs where type = 'secdef_enqueue_probe'),
  1,
  'enqueue_job inserts a valid job'
);
select is(
  (select last_seen_at is not null from profiles where id = '60000000-0000-4000-8000-000000000001'),
  true,
  'touch_last_seen updates the authenticated profile'
);
select is(
  (select count(*)::int from handles where id = '61000000-0000-4000-8000-000000000004'),
  0,
  'purge_verified_handle executes for the owning user'
);
select is(
  (select (get_sync_status('61000000-0000-4000-8000-000000000003')->>'queued')::boolean),
  false,
  'get_sync_status executes for the owning user'
);

select * from finish();
rollback;
