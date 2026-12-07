alter table profiles enable row level security;
alter table device_tokens enable row level security;
alter table handles enable row level security;
alter table verification_challenges enable row level security;
alter table public_handle_stats enable row level security;
alter table problems enable row level security;
alter table contests enable row level security;
alter table submissions enable row level security;
alter table solves enable row level security;
alter table tag_scores enable row level security;
alter table daily_ladders enable row level security;
alter table ladder_state enable row level security;
alter table ai_insights enable row level security;
alter table streaks enable row level security;
alter table sync_state enable row level security;
alter table jobs enable row level security;
alter table rate_limiter enable row level security;

revoke all on all tables in schema public from anon;
revoke all on all functions in schema public from anon;
revoke all on all tables in schema public from authenticated;
revoke all on all sequences in schema public from authenticated;
revoke all on all functions in schema public from authenticated;

grant select, insert, update, delete on profiles to authenticated;
grant select, insert, update, delete on device_tokens to authenticated;
grant select, insert, delete on handles to authenticated;
grant select on verification_challenges to authenticated;
grant select on public_handle_stats to authenticated;
grant select on problems to authenticated;
grant select on contests to authenticated;
grant select on submissions to authenticated;
grant select on solves to authenticated;
grant select on tag_scores to authenticated;
grant select on daily_ladders to authenticated;
grant select on ladder_state to authenticated;
grant select on ai_insights to authenticated;
grant select on streaks to authenticated;

grant usage, select on sequence device_tokens_id_seq to authenticated;
grant usage, select on sequence submissions_id_seq to authenticated;
grant usage, select on sequence daily_ladders_id_seq to authenticated;
grant usage, select on sequence ai_insights_id_seq to authenticated;

create function is_verified_owner(h uuid) returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from handles
    where id = h and user_id = auth.uid() and status = 'verified'
  )
$$;

revoke all on function is_verified_owner(uuid) from anon;

create policy self_all on profiles for all to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
create policy tok_all on device_tokens for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy streak_sel on streaks for select to authenticated
  using (user_id = auth.uid());

create policy h_sel on handles for select to authenticated
  using (user_id = auth.uid());
create policy h_ins on handles for insert to authenticated
  with check (user_id = auth.uid() and status = 'unverified' and verified_at is null);
create policy h_del on handles for delete to authenticated
  using (user_id = auth.uid());
revoke update on handles from authenticated;

create policy vc_sel on verification_challenges for select to authenticated
  using (exists (
    select 1 from handles h
    where h.id = handle_id and h.user_id = auth.uid()
  ));

create policy pub_stats on public_handle_stats for select to authenticated using (true);
create policy pub_prob on problems for select to authenticated using (true);
create policy pub_cont on contests for select to authenticated using (true);

create policy own_sub on submissions for select to authenticated
  using (is_verified_owner(handle_id));
create policy own_solv on solves for select to authenticated
  using (is_verified_owner(handle_id));
create policy own_tag on tag_scores for select to authenticated
  using (is_verified_owner(handle_id));
create policy own_lad on daily_ladders for select to authenticated
  using (is_verified_owner(handle_id));
create policy own_ls on ladder_state for select to authenticated
  using (is_verified_owner(handle_id));
create policy own_ai on ai_insights for select to authenticated
  using (is_verified_owner(handle_id));
