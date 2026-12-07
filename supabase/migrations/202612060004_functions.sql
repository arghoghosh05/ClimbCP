create or replace function acquire_slot(host text, max_wait_ms int)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  slot timestamptz;
begin
  select next_allowed_at
  into slot
  from rate_limiter
  where rate_limiter.host = $1
  for update;

  if not found then
    raise exception 'unknown host';
  end if;

  slot := greatest(now(), slot);
  if slot - now() > make_interval(secs => max_wait_ms / 1000.0) then
    return null;
  end if;

  update rate_limiter
  set next_allowed_at = slot + interval '2.1 seconds'
  where rate_limiter.host = $1;

  return slot;
end;
$$;

revoke all on function acquire_slot(text, int) from public;
revoke all on function acquire_slot(text, int) from anon;
revoke all on function acquire_slot(text, int) from authenticated;
grant execute on function acquire_slot(text, int) to service_role;
