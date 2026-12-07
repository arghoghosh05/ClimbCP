alter table public.ladder_state
  add column if not exists last_opened_day date;

create or replace function public.mark_today_opened(p_handle_id uuid)
returns date
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
  owner_tz text;
  local_day date;
begin
  select h.*
  into target
  from public.handles as h
  where h.id = p_handle_id
    and h.user_id = auth.uid()
    and h.status = 'verified'
  for update;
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
  insert into public.ladder_state (handle_id, last_opened_day)
  values (target.id, local_day)
  on conflict (handle_id) do update
  set last_opened_day = excluded.last_opened_day;

  return local_day;
end;
$$;

revoke all on function public.mark_today_opened(uuid) from public, anon;
grant execute on function public.mark_today_opened(uuid) to authenticated;

create or replace function public.apply_recalibration_for_day(
  p_handle_id uuid,
  p_evaluation_day date,
  p_now timestamptz
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.handles%rowtype;
  owner_tz text;
  state public.ladder_state%rowtype;
  day_start timestamptz;
  day_end timestamptz;
  engaged boolean;
  slot2_solved boolean;
  next_misses smallint;
begin
  if p_evaluation_day is null or p_now is null then
    raise exception 'invalid_recalibration_input';
  end if;

  select h.*
  into target
  from public.handles as h
  where h.id = p_handle_id
    and h.status = 'verified'
  for update;
  if not found then
    return false;
  end if;

  select p.tz
  into owner_tz
  from public.profiles as p
  where p.id = target.user_id;
  if owner_tz is null then
    raise exception 'profile_timezone_missing';
  end if;

  insert into public.ladder_state (handle_id)
  values (target.id)
  on conflict (handle_id) do nothing;

  select ls.*
  into state
  from public.ladder_state as ls
  where ls.handle_id = target.id
  for update;

  if state.last_eval_day is not null and state.last_eval_day >= p_evaluation_day then
    return false;
  end if;

  if state.mode = 'eased' then
    if state.eased_until > p_now then
      update public.ladder_state as ls
      set last_eval_day = p_evaluation_day
      where ls.handle_id = target.id;
    else
      update public.ladder_state as ls
      set mode = 'normal',
          rating_offset = 0,
          slot2_miss_streak = 0,
          eased_until = null,
          last_eval_day = p_evaluation_day
      where ls.handle_id = target.id;
    end if;
    return true;
  end if;

  day_start := p_evaluation_day::timestamp at time zone owner_tz;
  day_end := (p_evaluation_day + 1)::timestamp at time zone owner_tz;
  select
    coalesce(state.last_opened_day = p_evaluation_day, false)
    or exists (
      select 1
      from public.submissions as s
      where s.handle_id = target.id
        and s.submitted_at >= day_start
        and s.submitted_at < day_end
    )
  into engaged;

  if not engaged then
    update public.ladder_state as ls
    set last_eval_day = p_evaluation_day
    where ls.handle_id = target.id;
    return true;
  end if;

  select exists (
    select 1
    from public.daily_ladders as dl
    where dl.handle_id = target.id
      and dl.day = p_evaluation_day
      and dl.slot = 2
      and dl.status = 'solved'
  )
  into slot2_solved;

  if slot2_solved then
    update public.ladder_state as ls
    set slot2_miss_streak = 0,
        rating_offset = 0,
        last_eval_day = p_evaluation_day
    where ls.handle_id = target.id;
    return true;
  end if;

  next_misses := least(state.slot2_miss_streak + 1, 3)::smallint;
  if next_misses >= 3 then
    update public.ladder_state as ls
    set mode = 'eased',
        slot2_miss_streak = next_misses,
        rating_offset = -100,
        eased_until = p_now + interval '48 hours',
        last_eval_day = p_evaluation_day
    where ls.handle_id = target.id;
  else
    update public.ladder_state as ls
    set slot2_miss_streak = next_misses,
        rating_offset = 0,
        last_eval_day = p_evaluation_day
    where ls.handle_id = target.id;
  end if;

  return true;
end;
$$;

revoke all on function public.apply_recalibration_for_day(uuid, date, timestamptz)
  from public, anon, authenticated;
grant execute on function public.apply_recalibration_for_day(uuid, date, timestamptz)
  to service_role;

create or replace function public.evaluate_phase3_recalibrations()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  candidate record;
  local_now timestamp;
  evaluated integer := 0;
begin
  for candidate in
    select h.id, p.tz
    from public.handles as h
    join public.profiles as p on p.id = h.user_id
    where h.status = 'verified'
  loop
    local_now := now() at time zone candidate.tz;
    if extract(hour from local_now) = 0
      and extract(minute from local_now) >= 30
      and extract(minute from local_now) < 45
    then
      if public.apply_recalibration_for_day(
        candidate.id,
        local_now::date - 1,
        now()
      ) then
        evaluated := evaluated + 1;
      end if;
    end if;
  end loop;

  return evaluated;
end;
$$;

revoke all on function public.evaluate_phase3_recalibrations() from public, anon, authenticated;
grant execute on function public.evaluate_phase3_recalibrations() to service_role;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'climbcp_evaluate_phase3_recalibrations') then
    perform cron.unschedule('climbcp_evaluate_phase3_recalibrations');
  end if;
  perform cron.schedule(
    'climbcp_evaluate_phase3_recalibrations',
    '*/15 * * * *',
    $cron$select public.evaluate_phase3_recalibrations()$cron$
  );
end;
$$;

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
  state public.ladder_state%rowtype;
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

  select *
  into state
  from public.ladder_state as ls
  where ls.handle_id = target.id;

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
    'ladder_mode', case
      when state.mode = 'eased' and state.eased_until > now() then 'eased'
      else 'normal'
    end,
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
