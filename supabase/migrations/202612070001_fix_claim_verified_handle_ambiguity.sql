create or replace function public.claim_verified_handle(handle_id uuid, challenge_id uuid)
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
  select h.*
  into target
  from public.handles as h
  where h.id = claim_verified_handle.handle_id
  for update;
  if not found then
    raise exception 'handle_not_found';
  end if;

  select vc.*
  into challenge
  from public.verification_challenges as vc
  where vc.id = claim_verified_handle.challenge_id
    and vc.handle_id = claim_verified_handle.handle_id
    and vc.consumed = false
    and vc.expires_at > now()
  for update;
  if not found then
    raise exception 'challenge_not_found';
  end if;

  for old_row in
    select h.*
    from public.handles as h
    where h.platform = target.platform
      and h.handle_key = target.handle_key
      and h.status = 'verified'
      and h.id <> target.id
    for update
  loop
    update public.handles as h
    set status = 'unverified', verified_at = null
    where h.id = old_row.id;
    perform public.purge_private_data(old_row.id);
  end loop;

  update public.handles as h
  set status = 'verified', verified_at = now()
  where h.id = target.id;

  update public.verification_challenges as vc
  set consumed = true
  where vc.id = challenge.id;

  perform public.enqueue_job(
    'full_sync',
    jsonb_build_object('handle_id', target.id),
    3::smallint,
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

grant execute on function public.claim_verified_handle(uuid, uuid) to service_role;
