create or replace function public.request_sync(handle_id uuid)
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
  select h.*
  into target
  from public.handles as h
  where h.id = request_sync.handle_id
    and h.user_id = auth.uid()
    and h.status = 'verified';
  if not found then
    raise exception 'handle_not_verified';
  end if;

  select ss.*
  into sync
  from public.sync_state as ss
  where ss.handle_id = target.id;
  if found and sync.last_synced_at is not null
     and sync.last_synced_at > now() - interval '15 minutes' then
    return jsonb_build_object('queued', false, 'last_synced_at', sync.last_synced_at);
  end if;

  select j.id
  into existing_job
  from public.jobs as j
  where j.status in ('queued', 'running')
    and j.type = 'incremental_sync'
    and j.payload->>'handle_id' = target.id::text
  limit 1;
  if existing_job is not null then
    return jsonb_build_object('queued', false, 'last_synced_at', sync.last_synced_at);
  end if;

  existing_job := public.enqueue_job(
    'incremental_sync',
    jsonb_build_object('handle_id', target.id),
    3::smallint,
    now()
  );
  return jsonb_build_object(
    'queued', existing_job is not null,
    'last_synced_at', sync.last_synced_at
  );
end;
$$;

grant execute on function public.request_sync(uuid) to authenticated;
