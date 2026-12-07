alter table profiles add column if not exists last_seen_at timestamptz;

create or replace function touch_last_seen()
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  touched_at timestamptz := now();
begin
  update profiles
  set last_seen_at = touched_at
  where id = auth.uid();
  return touched_at;
end;
$$;

revoke all on function touch_last_seen() from public;
revoke all on function touch_last_seen() from anon;
grant execute on function touch_last_seen() to authenticated;
