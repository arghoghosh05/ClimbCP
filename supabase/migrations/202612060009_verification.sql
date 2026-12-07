create or replace function purge_private_data(handle_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from submissions where submissions.handle_id = purge_private_data.handle_id;
  delete from solves where solves.handle_id = purge_private_data.handle_id;
  delete from tag_scores where tag_scores.handle_id = purge_private_data.handle_id;
  delete from daily_ladders where daily_ladders.handle_id = purge_private_data.handle_id;
  delete from ladder_state where ladder_state.handle_id = purge_private_data.handle_id;
  delete from ai_insights where ai_insights.handle_id = purge_private_data.handle_id;
  update sync_state
  set last_external_id = 0,
      last_synced_at = null,
      backoff_until = null,
      last_error = null
  where sync_state.handle_id = purge_private_data.handle_id;
end;
$$;

create or replace function claim_verified_handle(handle_id uuid, challenge_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target handles%rowtype;
  old_row handles%rowtype;
  challenge verification_challenges%rowtype;
begin
  select * into target from handles where id = handle_id for update;
  if not found then
    raise exception 'handle_not_found';
  end if;

  select * into challenge
  from verification_challenges
  where id = challenge_id
    and handle_id = claim_verified_handle.handle_id
    and consumed = false
    and expires_at > now()
  for update;
  if not found then
    raise exception 'challenge_not_found';
  end if;

  for old_row in
    select * from handles
    where platform = target.platform
      and handle_key = target.handle_key
      and status = 'verified'
      and id <> target.id
    for update
  loop
    update handles set status = 'unverified', verified_at = null
    where id = old_row.id;
    perform purge_private_data(old_row.id);
  end loop;

  update handles
  set status = 'verified', verified_at = now()
  where id = target.id;

  update verification_challenges
  set consumed = true
  where id = challenge.id;

  perform enqueue_job(
    'full_sync',
    jsonb_build_object('handle_id', target.id),
    3,
    now()
  );

  return jsonb_build_object(
    'status', 'verified',
    'handle_id', target.id,
    'platform', target.platform,
    'handle', target.handle
  );
end;
$$;

create or replace function request_sync(handle_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  target handles%rowtype;
  sync sync_state%rowtype;
  existing_job bigint;
begin
  select * into target
  from handles
  where id = request_sync.handle_id
    and user_id = auth.uid()
    and status = 'verified';
  if not found then
    raise exception 'handle_not_verified';
  end if;

  select * into sync from sync_state where handle_id = target.id;
  if found and sync.last_synced_at is not null
     and sync.last_synced_at > now() - interval '15 minutes' then
    return jsonb_build_object('queued', false, 'last_synced_at', sync.last_synced_at);
  end if;

  select id into existing_job
  from jobs
  where status in ('queued', 'running')
    and type = 'incremental_sync'
    and payload->>'handle_id' = target.id::text
  limit 1;
  if existing_job is not null then
    return jsonb_build_object('queued', false, 'last_synced_at', sync.last_synced_at);
  end if;

  existing_job := enqueue_job(
    'incremental_sync',
    jsonb_build_object('handle_id', target.id),
    3,
    now()
  );
  return jsonb_build_object(
    'queued', existing_job is not null,
    'last_synced_at', sync.last_synced_at
  );
end;
$$;

create or replace function get_sync_status(handle_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  target handles%rowtype;
  sync sync_state%rowtype;
  queued boolean;
begin
  select * into target
  from handles
  where id = get_sync_status.handle_id
    and user_id = auth.uid();
  if not found then
    raise exception 'handle_not_owned';
  end if;

  select * into sync from sync_state where sync_state.handle_id = target.id;
  select exists (
    select 1 from jobs
    where status in ('queued', 'running')
      and payload->>'handle_id' = target.id::text
      and type in ('full_sync', 'incremental_sync', 'engine', 'streak')
  ) into queued;

  return jsonb_build_object(
    'last_synced_at', sync.last_synced_at,
    'last_error', sync.last_error,
    'queued', queued
  );
end;
$$;

create or replace function purge_verified_handle(handle_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target handles%rowtype;
begin
  select * into target
  from handles
  where id = purge_verified_handle.handle_id
    and user_id = auth.uid();
  if not found then raise exception 'handle_not_owned'; end if;
  perform purge_private_data(target.id);
  delete from handles where id = target.id;
end;
$$;

revoke all on function purge_private_data(uuid) from public, anon, authenticated;
revoke all on function claim_verified_handle(uuid, uuid) from public, anon, authenticated;
revoke all on function purge_verified_handle(uuid) from public, anon, authenticated;

grant execute on function purge_private_data(uuid) to service_role;
grant execute on function claim_verified_handle(uuid, uuid) to service_role;
grant execute on function request_sync(uuid) to authenticated;
grant execute on function get_sync_status(uuid) to authenticated;
grant execute on function purge_verified_handle(uuid) to authenticated;
