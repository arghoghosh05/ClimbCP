create table profiles (
  id uuid primary key references auth.users on delete cascade,
  display_name text,
  avatar_url text,
  tz text not null default 'UTC',
  notif_hour smallint not null default 9 check (notif_hour between 0 and 23),
  notif_enabled boolean not null default true,
  created_at timestamptz not null default now()
);

create table device_tokens (
  id bigserial primary key,
  user_id uuid not null references profiles on delete cascade,
  token text not null unique,
  platform text not null check (platform in ('android','ios','web')),
  last_seen timestamptz not null default now()
);

create table handles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles on delete cascade,
  platform platform not null,
  handle text not null,
  handle_key text generated always as (lower(handle)) stored,
  status verify_status not null default 'unverified',
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, platform, handle_key)
);

create table verification_challenges (
  id uuid primary key default gen_random_uuid(),
  handle_id uuid not null references handles on delete cascade,
  code text not null,
  method text not null check (method in ('profile_field','compile_error')),
  problem_key text,
  expires_at timestamptz not null,
  attempts smallint not null default 0,
  consumed boolean not null default false,
  created_at timestamptz not null default now()
);

create table public_handle_stats (
  platform platform not null,
  handle_key text not null,
  handle text not null,
  rating int,
  max_rating int,
  rank text,
  solved_count int,
  tag_distribution jsonb,
  rating_history jsonb,
  fetched_at timestamptz not null,
  primary key (platform, handle_key)
);

create table problems (
  platform platform not null,
  problem_key text not null,
  contest_id int,
  idx text,
  name text not null,
  contest_name text,
  rating int,
  tags text[] not null default '{}',
  solved_count int not null default 0,
  is_special boolean not null default false,
  canonical_key text not null,
  fetched_at timestamptz not null default now(),
  primary key (platform, problem_key)
);

create table contests (
  platform platform not null,
  contest_id int not null,
  name text,
  start_time timestamptz,
  duration_s int,
  phase text,
  type text,
  primary key (platform, contest_id)
);

create table submissions (
  id bigserial primary key,
  handle_id uuid not null references handles on delete cascade,
  external_id bigint not null,
  problem_key text not null,
  verdict verdict not null,
  submitted_at timestamptz not null,
  contest_id int,
  participant_type text,
  unique (handle_id, external_id)
);

create table solves (
  handle_id uuid references handles on delete cascade,
  problem_key text,
  first_attempt_at timestamptz,
  last_attempt_at timestamptz,
  first_ac_at timestamptz,
  wrong_before_ac smallint,
  wa smallint,
  tle smallint,
  mle smallint,
  re smallint,
  time_to_ac_s int,
  primary key (handle_id, problem_key)
);

create table tag_scores (
  handle_id uuid references handles on delete cascade,
  tag text,
  band_lo int,
  band_hi int,
  attempts int,
  solved int,
  ac_rate real,
  wrong_norm real,
  recency_u real,
  weakness real,
  status text check (status in ('scored','unexplored')),
  wa int,
  tle int,
  mle int,
  re int,
  friction14 int,
  computed_at timestamptz default now(),
  primary key (handle_id, tag)
);

create table daily_ladders (
  id bigserial primary key,
  handle_id uuid references handles on delete cascade,
  day date not null,
  slot smallint check (slot between 1 and 3),
  problem_key text,
  target_tag text,
  tag2 text,
  rating_lo int,
  rating_hi int,
  justification text,
  justification_src text check (justification_src in ('ai','template')),
  status text not null default 'pending' check (status in ('pending','solved','unavailable')),
  solved_at timestamptz,
  unique (handle_id, day, slot)
);

create table ladder_state (
  handle_id uuid primary key references handles on delete cascade,
  mode text not null default 'normal' check (mode in ('normal','eased')),
  slot2_miss_streak smallint not null default 0,
  rating_offset int not null default 0,
  eased_until timestamptz,
  last_eval_day date
);

create table ai_insights (
  id bigserial primary key,
  handle_id uuid references handles on delete cascade,
  kind text check (kind in ('weekly_note','autopsy','daily')),
  period_key text not null,
  payload jsonb not null,
  source text check (source in ('ai','template')),
  model text,
  input_hash text,
  created_at timestamptz default now(),
  unique (handle_id, kind, period_key)
);

create table streaks (
  user_id uuid primary key references profiles on delete cascade,
  current int not null default 0,
  longest int not null default 0,
  last_active_day date
);

create table sync_state (
  handle_id uuid primary key references handles on delete cascade,
  last_external_id bigint default 0,
  last_synced_at timestamptz,
  backoff_until timestamptz,
  last_error text
);

create table jobs (
  id bigserial primary key,
  type text not null,
  payload jsonb not null,
  priority smallint not null default 5,
  run_after timestamptz not null default now(),
  attempts smallint not null default 0,
  status text not null default 'queued',
  locked_at timestamptz,
  last_error text
);

create table rate_limiter (
  host text primary key,
  next_allowed_at timestamptz not null
);
