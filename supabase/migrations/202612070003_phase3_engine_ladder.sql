alter table public.daily_ladders
  add column created_at timestamptz not null default now();

create or replace function public.get_sync_status(handle_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
  sync public.sync_state%rowtype;
  active_job_status text;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = get_sync_status.handle_id
    and h.user_id = auth.uid();
  if not found then
    raise exception 'handle_not_owned';
  end if;

  select ss.*
  into sync
  from public.sync_state as ss
  where ss.handle_id = target.id;

  select j.status
  into active_job_status
  from public.jobs as j
  where j.status in ('queued', 'running')
    and j.payload->>'handle_id' = target.id::text
    and j.type in ('full_sync', 'incremental_sync', 'engine', 'streak')
  order by case when j.status = 'running' then 0 else 1 end, j.priority, j.run_after
  limit 1;

  return jsonb_build_object(
    'last_synced_at', sync.last_synced_at,
    'last_error', sync.last_error,
    'queued', active_job_status is not null,
    'job_status', active_job_status
  );
end;
$$;

grant execute on function public.get_sync_status(uuid) to authenticated;

create or replace function public.get_today_summary(p_handle_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
  owner_tz text;
  local_day date;
  day_start timestamptz;
  day_end timestamptz;
  solved_today integer;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = p_handle_id
    and h.user_id = auth.uid()
    and h.status = 'verified';
  if not found then
    raise exception 'handle_not_verified';
  end if;
  select p.tz
  into owner_tz
  from public.profiles as p
  where p.id = target.user_id;

  local_day := (now() at time zone owner_tz)::date;
  day_start := local_day::timestamp at time zone owner_tz;
  day_end := (local_day + 1)::timestamp at time zone owner_tz;

  select count(distinct coalesce(problem.canonical_key, h.platform::text || ':' || solve.problem_key))
  into solved_today
  from public.handles as h
  join public.solves as solve on solve.handle_id = h.id
  left join public.problems as problem
    on problem.platform = h.platform
   and problem.problem_key = solve.problem_key
  where h.user_id = target.user_id
    and h.status = 'verified'
    and solve.first_ac_at >= day_start
    and solve.first_ac_at < day_end;

  return jsonb_build_object(
    'local_date', local_day,
    'solved_today', solved_today
  );
end;
$$;

revoke all on function public.get_today_summary(uuid) from public, anon;
grant execute on function public.get_today_summary(uuid) to authenticated;

create or replace function public.request_ladder(handle_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
  owner_tz text;
  local_day date;
  engine_job_id bigint;
  ladder_job_id bigint;
  has_active_job boolean;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = request_ladder.handle_id
    and h.user_id = auth.uid()
    and h.status = 'verified';
  if not found then
    raise exception 'handle_not_verified';
  end if;

  select p.tz
  into owner_tz
  from public.profiles as p
  where p.id = target.user_id;
  local_day := (now() at time zone owner_tz)::date;

  if exists (
    select 1
    from public.daily_ladders as dl
    where dl.handle_id = target.id
      and dl.day = local_day
  ) then
    return jsonb_build_object(
      'queued', false,
      'ready', true,
      'day', local_day
    );
  end if;

  engine_job_id := public.enqueue_job(
    'engine',
    jsonb_build_object('handle_id', target.id),
    5::smallint,
    now()
  );
  ladder_job_id := public.enqueue_job(
    'ladder',
    jsonb_build_object('handle_id', target.id),
    5::smallint,
    now()
  );
  select exists (
    select 1
    from public.jobs as j
    where j.status in ('queued', 'running')
      and j.payload->>'handle_id' = target.id::text
      and j.type in ('engine', 'ladder')
  )
  into has_active_job;

  return jsonb_build_object(
    'queued', engine_job_id is not null or ladder_job_id is not null or has_active_job,
    'ready', false,
    'day', local_day
  );
end;
$$;

revoke all on function public.request_ladder(uuid) from public, anon;
grant execute on function public.request_ladder(uuid) to authenticated;

create or replace function public.replace_engine_results(
  p_handle_id uuid,
  p_solves jsonb,
  p_tag_scores jsonb
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = p_handle_id
    and h.status = 'verified'
  for update;
  if not found then
    return false;
  end if;

  delete from public.solves as s where s.handle_id = target.id;
  insert into public.solves (
    handle_id, problem_key, first_attempt_at, last_attempt_at, first_ac_at,
    wrong_before_ac, wa, tle, mle, re, time_to_ac_s
  )
  select
    target.id, item.problem_key, item.first_attempt_at, item.last_attempt_at,
    item.first_ac_at, item.wrong_before_ac, item.wa, item.tle, item.mle, item.re,
    item.time_to_ac_s
  from jsonb_to_recordset(coalesce(p_solves, '[]'::jsonb)) as item(
    problem_key text,
    first_attempt_at timestamptz,
    last_attempt_at timestamptz,
    first_ac_at timestamptz,
    wrong_before_ac smallint,
    wa smallint,
    tle smallint,
    mle smallint,
    re smallint,
    time_to_ac_s integer
  );

  delete from public.tag_scores as ts where ts.handle_id = target.id;
  insert into public.tag_scores (
    handle_id, tag, band_lo, band_hi, attempts, solved, ac_rate,
    wrong_norm, recency_u, weakness, status, wa, tle, mle, re, friction14,
    computed_at
  )
  select
    target.id, item.tag, item.band_lo, item.band_hi, item.attempts, item.solved,
    item.ac_rate, item.wrong_norm, item.recency_u, item.weakness, item.status,
    item.wa, item.tle, item.mle, item.re, item.friction14, now()
  from jsonb_to_recordset(coalesce(p_tag_scores, '[]'::jsonb)) as item(
    tag text,
    band_lo integer,
    band_hi integer,
    attempts integer,
    solved integer,
    ac_rate real,
    wrong_norm real,
    recency_u real,
    weakness real,
    status text,
    wa integer,
    tle integer,
    mle integer,
    re integer,
    friction14 integer
  );

  update public.daily_ladders as dl
  set status = 'solved',
      solved_at = (
        select min(s.submitted_at)
        from public.submissions as s
        where s.handle_id = target.id
          and s.problem_key = dl.problem_key
          and s.verdict = 'AC'
          and s.submitted_at >= dl.created_at
      )
  where dl.handle_id = target.id
    and dl.status = 'pending'
    and exists (
      select 1
      from public.submissions as s
      where s.handle_id = target.id
        and s.problem_key = dl.problem_key
        and s.verdict = 'AC'
        and s.submitted_at >= dl.created_at
    );

  return true;
end;
$$;

revoke all on function public.replace_engine_results(uuid, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.replace_engine_results(uuid, jsonb, jsonb) to service_role;

create or replace function public.insert_daily_ladder(
  p_handle_id uuid,
  p_day date,
  p_rows jsonb
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = p_handle_id
    and h.status = 'verified'
  for update;
  if not found then
    return false;
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) <> 3 then
    raise exception 'ladder_requires_three_slots';
  end if;

  insert into public.daily_ladders (
    handle_id, day, slot, problem_key, target_tag, tag2, rating_lo, rating_hi,
    justification, justification_src, status
  )
  select
    target.id, p_day, item.slot, item.problem_key, item.target_tag, item.tag2,
    item.rating_lo, item.rating_hi, item.justification, 'template', item.status
  from jsonb_to_recordset(p_rows) as item(
    slot smallint,
    problem_key text,
    target_tag text,
    tag2 text,
    rating_lo integer,
    rating_hi integer,
    justification text,
    status text
  )
  on conflict (handle_id, day, slot) do nothing;

  return true;
end;
$$;

revoke all on function public.insert_daily_ladder(uuid, date, jsonb) from public, anon, authenticated;
grant execute on function public.insert_daily_ladder(uuid, date, jsonb) to service_role;

create or replace function public.enqueue_phase3_ladders()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  inserted integer := 0;
begin
  insert into public.jobs (type, payload, priority, run_after)
  select
    'ladder',
    jsonb_build_object('handle_id', h.id),
    5,
    now()
  from public.handles as h
  join public.profiles as p on p.id = h.user_id
  where h.status = 'verified'
    and extract(hour from now() at time zone p.tz) = 4
    and not exists (
      select 1
      from public.daily_ladders as dl
      where dl.handle_id = h.id
        and dl.day = (now() at time zone p.tz)::date
    )
  on conflict do nothing;
  get diagnostics inserted = row_count;
  return inserted;
end;
$$;

revoke all on function public.enqueue_phase3_ladders() from public, anon, authenticated;
grant execute on function public.enqueue_phase3_ladders() to service_role;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'climbcp_enqueue_phase3_ladders') then
    perform cron.unschedule('climbcp_enqueue_phase3_ladders');
  end if;
  perform cron.schedule(
    'climbcp_enqueue_phase3_ladders',
    '0 * * * *',
    $cron$select public.enqueue_phase3_ladders()$cron$
  );
end;
$$;
