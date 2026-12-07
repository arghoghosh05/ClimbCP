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

  return true;
end;
$$;

revoke all on function public.replace_engine_results(uuid, jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.replace_engine_results(uuid, jsonb, jsonb) to service_role;

create or replace function public.mark_ladder_completions(
  p_handle_id uuid,
  p_completions jsonb
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
  owner_tz text;
  updated_count integer;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = p_handle_id
    and h.status = 'verified'
  for update;
  if not found then
    return 0;
  end if;

  select p.tz
  into owner_tz
  from public.profiles as p
  where p.id = target.user_id;
  if owner_tz is null then
    raise exception 'profile_timezone_missing';
  end if;
  if p_completions is null or jsonb_typeof(p_completions) <> 'array' then
    raise exception 'invalid_ladder_completions';
  end if;
  if jsonb_array_length(p_completions) = 0 then
    return 0;
  end if;

  with requested as (
    select distinct on (item.day, item.slot)
      item.day,
      item.slot,
      item.solved_at
    from jsonb_to_recordset(p_completions) as item(
      day date,
      slot smallint,
      solved_at timestamptz
    )
    order by item.day, item.slot, item.solved_at
  ),
  matching as (
    select
      dl.id,
      requested.solved_at as requested_solved_at,
      (
        select min(s.submitted_at)
        from public.submissions as s
        left join public.problems as submitted_problem
          on submitted_problem.platform = target.platform
         and submitted_problem.problem_key = s.problem_key
        left join public.problems as ladder_problem
          on ladder_problem.platform = target.platform
         and ladder_problem.problem_key = dl.problem_key
        where s.handle_id = target.id
          and s.verdict = 'AC'
          and s.submitted_at >= (dl.day::timestamp at time zone owner_tz)
          and s.submitted_at < ((dl.day + 1)::timestamp at time zone owner_tz)
          and (
            s.problem_key = dl.problem_key
            or (
              submitted_problem.canonical_key is not null
              and submitted_problem.canonical_key = ladder_problem.canonical_key
            )
          )
      ) as earliest_ac_at
    from public.daily_ladders as dl
    join requested
      on requested.day = dl.day
     and requested.slot = dl.slot
    where dl.handle_id = target.id
      and dl.status = 'pending'
      and dl.problem_key is not null
  )
  update public.daily_ladders as dl
  set status = 'solved',
      solved_at = matching.earliest_ac_at
  from matching
  where dl.id = matching.id
    and dl.status = 'pending'
    and matching.earliest_ac_at is not null
    and matching.requested_solved_at = matching.earliest_ac_at
    and matching.earliest_ac_at >= (dl.day::timestamp at time zone owner_tz)
    and matching.earliest_ac_at < ((dl.day + 1)::timestamp at time zone owner_tz);

  get diagnostics updated_count = row_count;
  return updated_count;
end;
$$;

revoke all on function public.mark_ladder_completions(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mark_ladder_completions(uuid, jsonb) to service_role;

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
  ladder_solved integer;
  streak public.streaks%rowtype;
  sync public.sync_state%rowtype;
  sync_queued boolean;
  active_job_status text;
  solved_at_local jsonb;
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
  if owner_tz is null then
    raise exception 'profile_timezone_missing';
  end if;

  local_day := (now() at time zone owner_tz)::date;
  day_start := local_day::timestamp at time zone owner_tz;
  day_end := (local_day + 1)::timestamp at time zone owner_tz;

  select count(distinct coalesce(
    problem.canonical_key,
    h.platform::text || ':' || solve.problem_key
  ))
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

  select count(*) filter (where dl.status = 'solved')::integer,
         coalesce(jsonb_object_agg(
           dl.slot::text,
           to_char(dl.solved_at at time zone owner_tz, 'HH24:MI')
         ) filter (where dl.status = 'solved'), '{}'::jsonb)
  into ladder_solved, solved_at_local
  from public.daily_ladders as dl
  where dl.handle_id = target.id
    and dl.day = local_day;

  select *
  into streak
  from public.streaks as s
  where s.user_id = target.user_id;

  select *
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
  sync_queued := active_job_status is not null;

  return jsonb_build_object(
    'local_date', local_day,
    'tz', owner_tz,
    'solved_today', coalesce(solved_today, 0),
    'ladder_solved', coalesce(ladder_solved, 0),
    'ladder_total', 3,
    'ladder_solved_at_local', coalesce(solved_at_local, '{}'::jsonb),
    'streak_effective', case
      when streak.last_active_day in (local_day, local_day - 1)
        then coalesce(streak.current, 0)
      else 0
    end,
    'streak_longest', coalesce(streak.longest, 0),
    'last_synced_at', sync.last_synced_at,
    'last_error', sync.last_error,
    'sync_queued', coalesce(sync_queued, false),
    'sync_job_status', active_job_status,
    'next_local_midnight', day_end
  );
end;
$$;

revoke all on function public.get_today_summary(uuid) from public, anon;
grant execute on function public.get_today_summary(uuid) to authenticated;
