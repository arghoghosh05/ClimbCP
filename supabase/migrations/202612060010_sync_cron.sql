create extension if not exists pg_cron;

create or replace function enqueue_phase2_syncs()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  inserted integer := 0;
begin
  insert into jobs (type, payload, priority, run_after)
  select
    'incremental_sync',
    jsonb_build_object('handle_id', h.id),
    5,
    now()
  from handles h
  join profiles p on p.id = h.user_id
  left join sync_state s on s.handle_id = h.id
  where h.status = 'verified'
    and (
      s.last_synced_at is null
      or (
        coalesce(p.last_seen_at, '-infinity'::timestamptz) > now() - interval '7 days'
        and s.last_synced_at <= now() - interval '1 hour'
      )
      or (
        coalesce(p.last_seen_at, '-infinity'::timestamptz) <= now() - interval '7 days'
        and s.last_synced_at <= now() - interval '1 day'
      )
    )
  on conflict do nothing;
  get diagnostics inserted = row_count;
  return inserted;
end;
$$;

create or replace function enqueue_phase2_streaks()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  inserted integer := 0;
begin
  insert into jobs (type, payload, priority, run_after)
  select 'streak',
         jsonb_build_object('handle_id', h.id),
         5,
         now()
  from handles h
  join profiles p on p.id = h.user_id
  where h.status = 'verified'
    and extract(hour from now() at time zone p.tz) = 0
  on conflict do nothing;
  get diagnostics inserted = row_count;
  return inserted;
end;
$$;

revoke all on function enqueue_phase2_streaks() from public, anon, authenticated;
grant execute on function enqueue_phase2_streaks() to service_role;

revoke all on function enqueue_phase2_syncs() from public, anon, authenticated;
grant execute on function enqueue_phase2_syncs() to service_role;

do $$
begin
  if exists (select 1 from cron.job where jobname = 'climbcp_enqueue_phase2_syncs') then
    perform cron.unschedule('climbcp_enqueue_phase2_syncs');
  end if;
  if exists (select 1 from cron.job where jobname = 'climbcp_reap_stale_jobs') then
    perform cron.unschedule('climbcp_reap_stale_jobs');
  end if;
  if exists (select 1 from cron.job where jobname = 'climbcp_enqueue_phase2_streaks') then
    perform cron.unschedule('climbcp_enqueue_phase2_streaks');
  end if;
  perform cron.schedule(
    'climbcp_enqueue_phase2_syncs',
    '0 * * * *',
    $cron$select enqueue_phase2_syncs()$cron$
  );
  perform cron.schedule(
    'climbcp_reap_stale_jobs',
    '*/5 * * * *',
    $cron$select reap_stale_jobs()$cron$
  );
  perform cron.schedule(
    'climbcp_enqueue_phase2_streaks',
    '0 * * * *',
    $cron$select enqueue_phase2_streaks()$cron$
  );
end;
$$;
