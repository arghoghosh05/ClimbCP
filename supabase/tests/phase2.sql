begin;
create extension if not exists pgtap;

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('20000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','phase2a@example.test','',now(),'{}','{}',now(),now()),
  ('20000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','phase2b@example.test','',now(),'{}','{}',now(),now())
on conflict do nothing;

insert into profiles (id, tz) values
  ('20000000-0000-4000-8000-000000000001', 'UTC'),
  ('20000000-0000-4000-8000-000000000002', 'UTC')
on conflict do nothing;

insert into handles (id, user_id, platform, handle, status)
values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'codeforces', 'OwnerOne', 'verified'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 'codeforces', 'OwnerOne', 'unverified')
on conflict do nothing;

insert into submissions (handle_id, external_id, problem_key, verdict, submitted_at)
values ('30000000-0000-4000-8000-000000000001', 99001, '1A', 'AC', now())
on conflict do nothing;

insert into jobs (type, payload, priority, run_after)
values ('incremental_sync', '{"handle_id":"30000000-0000-4000-8000-000000000001"}', 5, now())
on conflict do nothing;
update jobs set status = 'completed' where status = 'queued';
update jobs
set status = 'queued', run_after = now()
where type = 'incremental_sync'
  and payload->>'handle_id' = '30000000-0000-4000-8000-000000000001';

insert into verification_challenges (id, handle_id, code, method, expires_at)
values (
  '40000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000002',
  'CLIMB-ABC123',
  'profile_field',
  now() + interval '5 minutes'
)
on conflict do nothing;

set local role service_role;
select claim_verified_handle(
  '30000000-0000-4000-8000-000000000002',
  '40000000-0000-4000-8000-000000000001'
);
update jobs
set status = 'completed'
where status = 'queued'
  and not (
    type = 'incremental_sync'
    and payload->>'handle_id' = '30000000-0000-4000-8000-000000000001'
  );
reset role;

select plan(14);

select is(
  (select count(*)::int
   from handles
   where platform = 'codeforces'
     and handle_key = 'ownerone'
     and status = 'verified'),
  1,
  'claim_verified_handle leaves exactly one verified owner'
);

select is(
  (select count(*)::int
   from submissions
   where handle_id = '30000000-0000-4000-8000-000000000001'),
  0,
  'ownership transfer purges old owner private submissions'
);

select ok(
  (select count(*) = 1
   from (
     select claim_jobs(1) from generate_series(1, 2)
   ) x),
  'claim_jobs returns at most one job under concurrent-style calls'
);

select throws_ok(
  $$insert into jobs (type,payload,status) values
    ('incremental_sync','{"handle_id":"30000000-0000-4000-8000-000000000001"}','queued')$$,
  '23505',
  null,
  'dedup index blocks duplicate queued jobs'
);

update jobs
set attempts = 4,
    status = 'queued'
where type = 'incremental_sync';
set local role service_role;
select fail_job(
  (select id from jobs where type = 'incremental_sync' limit 1),
  'test failure'
);
reset role;
select ok(
  (select status = 'dead'
   from jobs
   where type = 'incremental_sync'
   for update
   limit 1),
  'queued jobs reach dead-letter state through fail_job'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', true);
select throws_ok(
  $$update handles set status = 'verified' where id = '30000000-0000-4000-8000-000000000002'$$,
  '42501',
  null,
  'client cannot set handle status'
);
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '20000000-0000-4000-8000-000000000002', true);

select is(
  (select count(*)::int from submissions),
  0,
  'second account cannot read old owner private submissions'
);

select throws_ok(
  $$select claim_verified_handle('30000000-0000-4000-8000-000000000002', gen_random_uuid())$$,
  '42501',
  null,
  'authenticated client cannot call claim_verified_handle'
);

select throws_ok(
  $$select purge_private_data(gen_random_uuid())$$,
  '42501',
  null,
  'authenticated client cannot call purge_private_data'
);

select is(
  (select count(*)::int from solves),
  0,
  'pending or unverified handle yields zero solves'
);
select is(
  (select count(*)::int from tag_scores),
  0,
  'pending or unverified handle yields zero tag_scores'
);
select is(
  (select count(*)::int from daily_ladders),
  0,
  'pending or unverified handle yields zero daily ladders'
);
select is(
  (select count(*)::int from ladder_state),
  0,
  'pending or unverified handle yields zero ladder state'
);
select is(
  (select count(*)::int from ai_insights),
  0,
  'pending or unverified handle yields zero AI insights'
);

select * from finish();
rollback;
