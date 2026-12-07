create unique index if not exists jobs_dedup_partial
  on jobs (type, ((payload->>'handle_id')))
  where status in ('queued', 'running');

create or replace function enqueue_job(
  type text,
  payload jsonb,
  priority smallint,
  run_after timestamptz default now()
)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  inserted_id bigint;
begin
  insert into jobs (type, payload, priority, run_after)
  values (enqueue_job.type, enqueue_job.payload, enqueue_job.priority, enqueue_job.run_after)
  on conflict do nothing
  returning id into inserted_id;
  return inserted_id;
end;
$$;

create or replace function claim_jobs(n int)
returns setof jobs
language plpgsql
security definer
set search_path = public
as $$
begin
  return query
  with claimed as (
    select j.id
    from jobs j
    where j.status = 'queued' and j.run_after <= now()
    order by j.priority, j.run_after
    for update skip locked
    limit greatest(n, 0)
  )
  update jobs j
  set status = 'running', locked_at = now()
  from claimed
  where j.id = claimed.id
  returning j.*;
end;
$$;

create or replace function fail_job(id bigint, error text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  next_attempts smallint;
begin
  update jobs
  set attempts = attempts + 1,
      last_error = error,
      status = case when attempts + 1 >= 5 then 'dead' else 'queued' end,
      run_after = case
        when attempts + 1 >= 5 then run_after
        else now() + (interval '2 seconds' * power(2::double precision, attempts + 1))
      end,
      locked_at = null
  where jobs.id = fail_job.id
  returning attempts into next_attempts;
end;
$$;

create or replace function reap_stale_jobs()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  reaped integer;
begin
  update jobs
  set status = case when attempts + 1 >= 5 then 'dead' else 'queued' end,
      attempts = attempts + 1,
      locked_at = null,
      run_after = now()
  where status = 'running'
    and locked_at < now() - interval '10 minutes';
  get diagnostics reaped = row_count;
  return reaped;
end;
$$;

revoke all on function enqueue_job(text, jsonb, smallint, timestamptz) from public, anon, authenticated;
revoke all on function claim_jobs(int) from public, anon, authenticated;
revoke all on function fail_job(bigint, text) from public, anon, authenticated;
revoke all on function reap_stale_jobs() from public, anon, authenticated;
grant execute on function enqueue_job(text, jsonb, smallint, timestamptz) to service_role;
grant execute on function claim_jobs(int) to service_role;
grant execute on function fail_job(bigint, text) to service_role;
grant execute on function reap_stale_jobs() to service_role;
