ClimbCP: System Architecture & Master Build Specification
Blueprint v1.0 · com.climbcp.app · Spec only, no application code · Prepared Dec 6, 2026
0. Locked Decisions
Area
Decision
App
Flutter 3, one codebase for Android, iOS, Web
Backend
Supabase free tier: Postgres, Auth (Google), RLS, Edge Functions, pg_cron
Workers
GitHub Actions scheduled workflows (outbound Codeforces calls, LLM calls, FCM sends)
Push
Firebase Cloud Messaging HTTP v1 (free)
AI
OpenAI-compatible client; chain Groq free → OpenRouter :free → Ollama (dev only) → deterministic templates
Access model
Public Primary Analytics for any handle; Full Analytics only for the verified owner, enforced by Postgres RLS (not by the UI)
Typography
'Courier New', Courier, monospace everywhere, with a bundled metric-compatible fallback font
1. Recommended Free-Tier Tech Stack
1.1 Comparison
Criterion
Flutter + Firebase
Next.js PWA + Supabase
Flutter + Supabase + GH Actions (chosen)
Platforms
Android, iOS, Web
Web and installable PWA; no store binaries
Android, iOS, Web
Scheduled jobs at $0
Cloud Functions and Cloud Scheduler need the Blaze plan (card on file)
pg_cron and Edge Functions work; heavy outbound jobs awkward
pg_cron enqueues; GH Actions runs outbound work
Public vs private split
Separate collections plus rules; no joins
RLS
RLS plus SQL aggregation
Tag and percentile analytics
In client or in paid functions
SQL
SQL
Push
FCM native
Web Push; iOS only for installed PWAs (iOS 16.4+)
FCM native plus web push
Courier New fidelity
Canvas, identical pixels
CSS, OS-dependent
Canvas, identical pixels
Solo-dev effort
Low
Lowest
Medium (Dart plus TypeScript)
$0 risk
Blaze billing surprise
Free project pauses when idle
Same pause risk; mitigated by a daily keepalive
Decision: Flutter + Supabase + FCM + GitHub Actions. The two-tier access rule is the riskiest requirement, and Postgres RLS expresses it in a few auditable lines. Flutter gives one UI codebase with pixel-identical monospace rendering.
Honest $0 caveats (verify current free-tier limits at build time, they change):
• Shipping to the App Store and APNs push requires Apple Developer Program (about $99/year). Android (APK, then Play at a one-time $25) and Web are truly $0. Plan iOS as a later paid step.
• Supabase free projects pause after about a week of inactivity; a daily GH Actions ping prevents it.
• Firebase is used only for FCM (no Firestore, no Functions), so Blaze is never required.
• Courier New is proprietary and absent on Android. Bundle Cousine (or Liberation Mono, both metric-compatible and open-licensed) and declare it as the first fallback.
1.2 System Diagram
Flutter app (Android / iOS / Web)
  | Supabase Auth (Google OAuth) + PostgREST (RLS enforced) + Edge Fn calls
  v
Supabase Postgres  <-- Edge Functions: start-verification, check-verification, lookup-handle
  ^        ^
  |        +-- pg_cron: enqueue jobs, streak close, ladder eval (SQL only)
  | service role
GitHub Actions workers (TypeScript): sync, engine, ai, push
  +--> Codeforces API  (global limiter: 1 req / 2.1 s)
  +--> LLM chain       (Groq -> OpenRouter :free -> Ollama -> templates)
  +--> FCM HTTP v1
Interactive public lookups and verification checks call Codeforces from Edge Functions, but only through the shared Postgres limiter (section 2.4). Workers use the same limiter, so the combined rate never exceeds one request per 2.1 seconds.
1.3 Repository Layout and Environment
• /app Flutter project; /supabase migrations and Edge Functions; /workers TypeScript jobs and adapters; /shared JSON schemas, prompt templates, test fixtures.
• Env vars: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY (workers only), FCM_SERVICE_ACCOUNT_JSON (workers only), LLM_PROVIDERS (ordered list), LLM_<NAME>_BASE_URL, LLM_<NAME>_API_KEY, LLM_<NAME>_MODEL, LLM_TIMEOUT_MS=20000, LLM_MAX_TOKENS=350, LLM_DAILY_CAP_<NAME>.
• The service role key never ships in the app.
2. Database Schema and Security Rules
2.1 Tables (PostgreSQL)
create type platform as enum ('codeforces','atcoder','cses','leetcode','vjudge');
create type verify_status as enum ('unverified','pending','verified','expired');
create type verdict as enum ('AC','WA','TLE','MLE','RE','CE','OTHER');

create table profiles (
  id uuid primary key references auth.users on delete cascade,
  display_name text, avatar_url text,
  tz text not null default 'UTC',
  notif_hour smallint not null default 9 check (notif_hour between 0 and 23),
  notif_enabled boolean not null default true,
  created_at timestamptz not null default now());

create table device_tokens (
  id bigserial primary key,
  user_id uuid not null references profiles on delete cascade,
  token text not null unique,
  platform text not null check (platform in ('android','ios','web')),
  last_seen timestamptz not null default now());

create table handles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles on delete cascade,
  platform platform not null,
  handle text not null,
  handle_key text generated always as (lower(handle)) stored,
  status verify_status not null default 'unverified',
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, platform, handle_key));
create unique index one_verified_owner on handles (platform, handle_key) where status = 'verified';

create table verification_challenges (
  id uuid primary key default gen_random_uuid(),
  handle_id uuid not null references handles on delete cascade,
  code text not null,               -- 'CLIMB-' + 6 chars, CSPRNG
  method text not null check (method in ('profile_field','compile_error')),
  problem_key text,                 -- compile_error method only
  expires_at timestamptz not null,  -- created + 5 min
  attempts smallint not null default 0,
  consumed boolean not null default false,
  created_at timestamptz not null default now());

-- PUBLIC tier: readable by every signed-in user, written only by workers
create table public_handle_stats (
  platform platform not null, handle_key text not null, handle text not null,
  rating int, max_rating int, rank text, solved_count int,
  tag_distribution jsonb,   -- [{tag, solved}] top 12
  rating_history jsonb,     -- [{t, rating}] last 60 contests
  fetched_at timestamptz not null,
  primary key (platform, handle_key));

create table problems (
  platform platform not null, problem_key text not null,   -- '1420C'
  contest_id int, idx text, name text not null, contest_name text,
  rating int, tags text[] not null default '{}',
  solved_count int not null default 0,
  is_special boolean not null default false,
  canonical_key text not null,
  fetched_at timestamptz not null default now(),
  primary key (platform, problem_key));
create index on problems using gin (tags);
create index on problems (platform, rating);

create table contests (
  platform platform not null, contest_id int not null,
  name text, start_time timestamptz, duration_s int, phase text, type text,
  primary key (platform, contest_id));

-- PRIVATE tier: verified owner only
create table submissions (
  id bigserial primary key,
  handle_id uuid not null references handles on delete cascade,
  external_id bigint not null, problem_key text not null,
  verdict verdict not null, submitted_at timestamptz not null,
  contest_id int, participant_type text,
  unique (handle_id, external_id));
create index on submissions (handle_id, submitted_at desc);
create index on submissions (handle_id, problem_key);

create table solves (            -- derived, one row per attempted problem
  handle_id uuid references handles on delete cascade,
  problem_key text, first_attempt_at timestamptz, last_attempt_at timestamptz,
  first_ac_at timestamptz, wrong_before_ac smallint,
  wa smallint, tle smallint, mle smallint, re smallint,
  time_to_ac_s int,              -- first_ac_at - first_attempt_at
  primary key (handle_id, problem_key));

create table tag_scores (
  handle_id uuid references handles on delete cascade, tag text,
  band_lo int, band_hi int, attempts int, solved int,
  ac_rate real, wrong_norm real, recency_u real, weakness real,
  status text check (status in ('scored','unexplored')),
  wa int, tle int, mle int, re int, friction14 int,
  computed_at timestamptz default now(),
  primary key (handle_id, tag));

create table daily_ladders (
  id bigserial primary key,
  handle_id uuid references handles on delete cascade,
  day date not null, slot smallint check (slot between 1 and 3),
  problem_key text, target_tag text, tag2 text,
  rating_lo int, rating_hi int,
  justification text, justification_src text check (justification_src in ('ai','template')),
  status text not null default 'pending' check (status in ('pending','solved','unavailable')),
  solved_at timestamptz,
  unique (handle_id, day, slot));

create table ladder_state (
  handle_id uuid primary key references handles on delete cascade,
  mode text not null default 'normal' check (mode in ('normal','eased')),
  slot2_miss_streak smallint not null default 0,
  rating_offset int not null default 0,
  eased_until timestamptz, last_eval_day date);

create table ai_insights (
  id bigserial primary key,
  handle_id uuid references handles on delete cascade,
  kind text check (kind in ('weekly_note','autopsy','daily')),
  period_key text not null,       -- '2026-W49' | contest id | '2026-12-06'
  payload jsonb not null,
  source text check (source in ('ai','template')), model text, input_hash text,
  created_at timestamptz default now(),
  unique (handle_id, kind, period_key));

create table streaks (
  user_id uuid primary key references profiles on delete cascade,
  current int not null default 0, longest int not null default 0, last_active_day date);

create table sync_state (
  handle_id uuid primary key references handles on delete cascade,
  last_external_id bigint default 0, last_synced_at timestamptz,
  backoff_until timestamptz, last_error text);

create table jobs (
  id bigserial primary key, type text not null, payload jsonb not null,
  priority smallint not null default 5, run_after timestamptz not null default now(),
  attempts smallint not null default 0,
  status text not null default 'queued', locked_at timestamptz, last_error text);
create index on jobs (status, priority, run_after);

create table rate_limiter (host text primary key, next_allowed_at timestamptz not null);
Auth model: Edge Functions start-verification, check-verification, lookup-handle and workers use the service role. The client uses only the anon key plus the user JWT.
2.2 Caching TTLs and Sync Rules
Data
Source
TTL
Refresh trigger
problemset.problems
CF
24 h
Daily worker (1 request)
contest.list
CF
30 min
Worker
Public user.info
CF
30 min
Lookup (stale → refresh)
Public user.rating
CF
6 h
Lookup
Public tag distribution
user.status (from=1&count=10000, one request) joined to problems
24 h
Lookup
Verified submissions
user.status incremental, newest first, stop at last_external_id
15 min on app open; hourly if opened in last 7 days; else daily
Worker
Derived tables
Engine
Recomputed after each sync that added rows
Worker
A cold public lookup costs three CF requests (about 6.5 s through the limiter), so the UI shows a progress skeleton; a warm lookup returns instantly.
2.3 Row-Level Security Policies
alter table profiles, device_tokens, handles, verification_challenges, public_handle_stats,
  problems, contests, submissions, solves, tag_scores, daily_ladders, ladder_state,
  ai_insights, streaks, sync_state, jobs, rate_limiter enable row level security;
revoke all on all tables in schema public from anon;

create function is_verified_owner(h uuid) returns boolean
  language sql stable security definer set search_path = public as $$
  select exists (select 1 from handles
    where id = h and user_id = auth.uid() and status = 'verified') $$;

-- own account
create policy self_all on profiles for all to authenticated
  using (id = auth.uid()) with check (id = auth.uid());
create policy tok_all on device_tokens for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy streak_sel on streaks for select to authenticated using (user_id = auth.uid());

-- handles: client may add (always unverified), list and delete own; never update status
create policy h_sel on handles for select to authenticated using (user_id = auth.uid());
create policy h_ins on handles for insert to authenticated
  with check (user_id = auth.uid() and status = 'unverified' and verified_at is null);
create policy h_del on handles for delete to authenticated using (user_id = auth.uid());
revoke update on handles from authenticated;   -- edit = delete + re-add

create policy vc_sel on verification_challenges for select to authenticated
  using (exists (select 1 from handles h where h.id = handle_id and h.user_id = auth.uid()));

-- PUBLIC tier
create policy pub_stats on public_handle_stats for select to authenticated using (true);
create policy pub_prob  on problems  for select to authenticated using (true);
create policy pub_cont  on contests  for select to authenticated using (true);

-- PRIVATE tier: verified owner only
create policy own_sub  on submissions   for select to authenticated using (is_verified_owner(handle_id));
create policy own_solv on solves        for select to authenticated using (is_verified_owner(handle_id));
create policy own_tag  on tag_scores    for select to authenticated using (is_verified_owner(handle_id));
create policy own_lad  on daily_ladders for select to authenticated using (is_verified_owner(handle_id));
create policy own_ls   on ladder_state  for select to authenticated using (is_verified_owner(handle_id));
create policy own_ai   on ai_insights   for select to authenticated using (is_verified_owner(handle_id));

-- no policies on sync_state, jobs, rate_limiter: service role only
Rules that make the split hold: (1) clients have no write policy on any private or public-stats table; (2) workers compute private tables only for handles with status = 'verified'; (3) when a handle is deleted or loses verification, on delete cascade or an explicit purge removes all derived rows; (4) a verified owner can never read another user's private rows because is_verified_owner checks auth.uid() server-side. Equivalent Firestore rule if ever ported: allow read: if request.auth.uid == resource.data.owner_uid && resource.data.verified == true on /private/{doc}.
2.4 Distributed Rate Limiter (Codeforces: 1 request per 2 s)
SQL function acquire_slot(host, max_wait_ms): in one transaction, lock the rate_limiter row, compute slot = greatest(now(), next_allowed_at), set next_allowed_at = slot + 2.1 s, return slot. The caller sleeps until slot, then calls CF. Interactive callers pass max_wait_ms = 8000 and return a “busy, retry” state if the slot is later. Workers batch at most 20 requests per run, so interactive requests are never starved. On CF Call limit exceeded or HTTP 503/429: wait 2, 4, 8 s (max 3 retries), then requeue the job with run_after = now() + 5 min.
3. Handle Ownership Verification and Platform Adapters
3.1 State Diagram (no passwords ever collected or stored)
UNVERIFIED --Verify tapped--> PENDING (code issued, T+5:00)
PENDING --Check ok--------------------------> VERIFIED
PENDING --Check mismatch, attempts < 5------> PENDING
PENDING --attempts = 5 or timer > 5:00------> EXPIRED --Restart--> PENDING
PENDING --CF API error (no attempt used)----> PENDING
VERIFIED --user removes / handle vanishes---> UNVERIFIED (derived data purged)
3.2 Flow
1.  User taps Verify on a handle. Edge Function start-verification enforces limits (3 challenges per handle per hour, 10 per user per day), generates CLIMB- plus 6 Crockford-base32 characters from a CSPRNG, inserts a challenge expiring in 5 minutes, and returns it.
2.  Method A (default), profile field: the UI shows the code and instructs: Codeforces → Settings → Social → put the code in First name or Organization → Save.
3.  Method B, compile error: the server picks a random problem from a fixed pool of old problems (for example 4A, 1A, 50A, 71A, 231A); the user submits deliberately non-compiling code to it from that handle within the window.
4.  User taps Check. check-verification acquires a limiter slot, then: Method A calls user.info?handles=H and passes if firstName, lastName or organization contains the code (case-insensitive, constant-time compare); Method B calls user.status?handle=H&from=1&count=10 and passes if a COMPILATION_ERROR submission to the assigned problem has creationTimeSeconds inside the window.
5.  On success, one transaction sets status = 'verified', marks the challenge consumed, and transfers ownership: if another user already verified the same handle, that row is set to unverified and its derived data purged (proof of control wins). Then a high-priority full_sync job is enqueued. The UI tells the user they may now remove the code.
6.  Handle renames: if user.info later returns “handle not found”, mark the handle stale, notify the user, and require re-verification.
7.  Method C (API key and secret) is excluded from MVP because it would require holding a secret. If added later, it must be used once and never persisted.
3.3 PlatformAdapter Contract (interface only)
type PlatformId = 'codeforces' | 'atcoder' | 'cses' | 'leetcode' | 'vjudge';
interface Capabilities {
  rating: boolean; tags: boolean; problemRatings: boolean;
  submissions: boolean; contests: boolean;
  verification: ('profile_field' | 'compile_error')[];   // empty = cannot verify
}
interface PlatformAdapter {
  readonly id: PlatformId;
  readonly capabilities: Capabilities;
  readonly minIntervalMs: number;
  normalizeHandle(raw: string): { handle: string; key: string };
  fetchProfile(handle: string): Promise<{ rating?: number; maxRating?: number; rank?: string; solvedCount: number }>;
  fetchRatingHistory(handle: string): Promise<{ t: number; rating: number }[]>;
  fetchSubmissions(handle: string, cursor?: string):
    Promise<{ items: NormalizedSubmission[]; nextCursor?: string; done: boolean }>;
  fetchProblemCatalog(): Promise<NormalizedProblem[]>;
  fetchContests(): Promise<NormalizedContest[]>;
  startChallenge?(handle: string): Promise<Challenge>;
  checkChallenge?(handle: string, c: Challenge): Promise<'ok' | 'mismatch' | 'error'>;
}
// NormalizedSubmission: { externalId, problemKey, verdict, submittedAt, contestId?, participantType? }
// NormalizedProblem: { problemKey, name, rating?, tags[], solvedCount, isSpecial, canonicalKey }
Adding a platform = one adapter file, one registry entry, one enum migration, one icon. Engine and UI read capabilities and degrade automatically.
Platform
Source
Capabilities
Verification
Codeforces (MVP)
Official API (user.info, user.rating, user.status, problemset.problems, contest.list)
All
Profile field, compile error
AtCoder
Unofficial AtCoder Problems API plus profile and history JSON pages; best effort
Rating, submissions, no tags: Overview only, engine and ladder disabled
Affiliation field
CSES
No API; public user page scrape of solved count
Solved count only
None possible: counted as “unverified” in totals, excluded from streaks
LeetCode / VJudge
Unofficial endpoints, check each site’s terms before building
Later
Later
4. Exact Formulas and Edge-Case Rules
4.1 Effective Rating
• Rated user (at least one rated contest): R = current rating.
• Unrated: take distinct solved problems with a rating (last 365 days if at least 10 exist, else all time), sort ascending, R = value at index ceil(0.75 · n) (nearest-rank P75). If n < 10, R = 800.
• Clamp R to [800, 3500]; snap R̃ = 100 · round(R / 100) (CF problem ratings are multiples of 100).
• Active band: B = [R̃ − 200, R̃ + 200] inclusive.
4.2 Weakness Score per Tag
Input: submissions in the last 365 days on rated problems in B. Ignore tags starting with *. A problem counts toward every tag it carries. CE and OTHER verdicts are ignored.
For tag t, let n_t be attempted problems and s_t solved problems.
• If n_t < 3: status unexplored, no score.
• Smoothed AC rate: a_t = (s_t + 2·ā) / (n_t + 2), where ā is the band-wide problem-level AC rate (0.5 if none).
• Wrong-attempt term: for each attempted problem i, wrong_i = min(5, non-AC attempts before first AC, or all non-AC if unsolved); w_t = mean(wrong_i) / 5.
• Recency term: ρ_i = 0.5^(d_i / 30) with d_i days since the last submission on problem i; u_t = Σ ρ_i · [unsolved_i] / Σ ρ_i.
W_t = 100 · ( 0.50·(1 − a_t) + 0.30·w_t + 0.20·u_t )      (higher = weaker)
M_t = 100 − W_t                                              (mastery)
Ranking: scored tags by W descending; ties by larger n_t, then alphabetical. Strong tag: M ≥ 65 and n_t ≥ 5 (if none, the highest-M scored tag). Verdict breakdown per tag: counts of WA, TLE, MLE, RE among non-AC attempts; friction14 = WA + TLE in the last 14 days.
4.3 Problem Filtering (hard rules)
• Rated, canonical_key not already solved by the user (any platform), contest phase FINISHED, tag set does not include *special, contest name does not contain “April Fools”.
• solved_count ≥ 500 for Slot 3 (never relaxed); ≥ 200 for Slots 1 and 2.
• Not served to this user in the last 14 days; no two slots from the same contest in one day.
4.4 Daily Ladder Generation (deterministic)
Windows use R' = R̃ + rating_offset (offset is 0 or −100, floor 800).
Slot
Rating window
Tag rule
1 Warm-up
[R'−100, R']
Among weakness ranks 2 to 6, the tag with max friction14 (tie: higher W)
2 Core
[R', R'+100]
Weakest tag (rank 1)
3 Stretch
[R'+150, R'+250], which is exactly R'+200 for multiples of 100
Problem carrying a strong tag AND a weak tag; try (strong, #1), (strong, #2), (strong, #3)
Selection: score each candidate q = log10(solved_count) + 0.5·(number of target tags matched); take the top 8; pick one using a PRNG seeded by SHA256(user_id | local_date) so a rerun gives the same ladder. Prefer different tags for Slots 1 and 2.
Fallbacks in order: widen the window by 100 on the easy side only (never above R̃+300), then use the next weakest tag, then relax Slots 1–2 to solved_count ≥ 50; if still empty, mark the slot unavailable.
Cold start (no scored tags): Slot 2 tag follows the order implementation, math, greedy, brute force, constructive algorithms, sortings, strings, binary search, dp, graphs, choosing the first tag still unexplored; Slot 3 uses any problem carrying two unexplored tags.
4.5 Stall Recalibration State Machine
Evaluated at 00:30 in the user’s time zone for the previous local day. A day is engaged if the user opened the ladder or made any submission; non-engaged days change nothing.
State
Event
Next state / action
NORMAL
Engaged day, Slot 2 solved
miss_streak = 0
NORMAL
Engaged day, Slot 2 unsolved
miss_streak += 1
NORMAL
miss_streak = 3
EASED: rating_offset = −100, eased_until = now + 48 h, show banner
EASED
Within 48 h
Offset applies to all slots; miss_streak frozen; no re-trigger
EASED
now ≥ eased_until
NORMAL, offset 0, miss_streak = 0
4.6 Streaks and Cross-Platform Aggregation
• A local day is active if at least one AC exists on any verified platform. Streak increments on consecutive active days; no freezes. Unverified platforms never count toward streaks.
• Total solved (deduplicated): union of canonical_key across all linked platforms. VJudge solves map to their origin judge’s key, so a VJudge solve of a CF problem the user already solved on CF counts once.
• Codeforces duplicates (Div1/Div2 versions of the same problem): treat as one canonical problem when normalized names match and contest IDs differ by at most 1. This is a documented heuristic.
• The per-platform breakdown shows raw per-platform counts; the headline total shows the deduplicated count with a footnote when they differ.
5. Background Sync and Silent AI Pipeline
5.1 Cron Schedule
Job
Runner
Schedule
Action
keepalive
GH Actions
daily 03:00 UTC
One trivial query so the free project never pauses
problemset-refresh
GH Actions
daily 02:00 UTC
problemset.problems → upsert problems, compute canonical_key
contest-refresh
GH Actions
every 30 min
contest.list; for newly FINISHED contests, enqueue ai_autopsy for verified users whose user.rating shows that contest
sync-drain
GH Actions
every 15 min (GitHub may delay)
Claim up to 20 jobs by priority and run them
enqueue-sync
pg_cron
hourly
Enqueue incremental_sync per the TTL rules in 2.2
engine
queue job
after any sync that added rows
Rebuild solves, then tag_scores
ladder-gen
pg_cron enqueues, worker runs
hourly; fires when user local hour = 4
Sync, engine, ladder, then one ai_daily job
recalibration-eval
pg_cron
hourly; fires at local 00:30
State machine 4.5
streak-close
pg_cron
hourly; fires at local midnight
Roll streak forward or reset
push
GH Actions
every 15 min
Send to users whose local time reached notif_hour and who were not notified today
weekly-note
pg_cron enqueues
local Sunday 18:00
ai_weekly job
Cost check: GitHub Actions is free and unlimited for public repositories but capped at 2,000 minutes/month for private ones. Running sync-drain every 15 minutes can exceed that on a private repo, so either keep the workers repo public (secrets live in GH Secrets, never in code) or drop the drain to every 30 minutes.
5.2 Job Queue and Rate-Limit Design
• Claim query: select queued jobs with run_after <= now() ordered by priority, run_after, for update skip locked, limit 20; set status = 'running', locked_at = now().
• Priorities: 1 verification and interactive lookup, 3 first full sync, 5 incremental sync, 8 catalog refresh, 9 AI and push.
• Job types: full_sync, incremental_sync, public_refresh, engine, ladder, ai_daily, ai_weekly, ai_autopsy, push.
• Dedup: unique partial index on (type, payload->>'handle_id') where status in (queued, running).
• Reaper: running for more than 10 minutes returns to queued with attempts + 1; after 5 attempts status becomes dead and is logged.
• Every CF call goes through acquire_slot (2.4). Capacity at 2.1 s per request is about 41,000 requests/day; an incremental sync costs about 1 to 3, so this comfortably serves thousands of active users.
5.3 LLM Client Behavior
• Provider chain from LLM_PROVIDERS, for example groq,openrouter,ollama. All speak the OpenAI chat-completions format, so switching is configuration only.
• Request: temperature 0.3, max_tokens 350, response_format json_schema when the provider supports it, else json_object plus local validation.
• Validation after every response: JSON Schema, length caps, and a numeric guard (every number in the output must appear in the input payload; otherwise reject).
• Invalid JSON: one repair retry (“Return only valid JSON matching the schema”), then fall through.
• HTTP 429: honor Retry-After up to 10 s, otherwise move to the next provider immediately. 5xx or timeout: next provider. Chain exhausted: deterministic template (5.7), stored with source = 'template'.
• A regeneration job may upgrade template rows to AI within 24 h once a provider recovers. The app never waits on AI: ladders and cards render with templates first.
• Cache key input_hash = sha256(kind | prompt_version | payload); identical inputs never call the LLM twice. A per-provider daily call cap (LLM_DAILY_CAP_<NAME>) stops runaway usage.
• Privacy: payloads contain no handle, email or display name; only numbers, enums, tag names and problem keys. This also removes prompt-injection surface from user-controlled strings.
5.4 Compact Payload Example (about 120 tokens)
{"kind":"daily","R":1400,"streak":6,"eased":false,
 "slots":[{"s":1,"p":"1352C","r":1300,"tag":"math","ac":62,"wa14":3},
          {"s":2,"p":"1409D","r":1500,"tag":"dp","ac":31,"wa14":2},
          {"s":3,"p":"1560E","r":1600,"tag":"graphs+dp","ac":31,"wa14":2}],
 "unexplored":["geometry"],"style":"direct"}
Percentages are sent as integers so the numeric guard can match them exactly. style is one of curious | direct | challenge | calm, chosen by hash(user_id, date) mod 4 so push copy varies day to day but is reproducible.
5.5 Prompt Templates
System prompt (shared by all kinds):
You write short coaching text for a competitive-programming practice app.
Output ONLY one JSON object that matches SCHEMA. No markdown, no preamble.
Use ONLY facts and numbers that appear in INPUT. Never invent ratings, counts, tags or problems.
Tone: terse, specific, encouraging. Second person. No emojis, no exclamation marks.
Never mention being an AI. Respect every maxLength.
User prompt, daily:
KIND=daily
SCHEMA={{daily_schema}}
INPUT={{payload_json}}
Task: For each slot write ONE sentence (max 140 chars) saying why that problem fits,
citing its tag and one number from INPUT. Then write one push notification:
title max 40 chars, body max 110 chars. Match INPUT.style. If streak >= 3, mention the streak number.
User prompt, weekly_note: input {"R":1400,"d_rating":35,"solved":11,"ac":58,"best":"greedy","worst":"dp","top_verdict":"WA","median_min":18,"streak":6}. Task: exactly 3 bullets in this order: one strength, one weakness, one concrete action for next week; each max 140 chars, each citing at least one number.
User prompt, autopsy: input {"d_rating":-23,"rank":2310,"solved":2,"attempted_unsolved":[{"p":"C","wa":4}],"first_ac_min":{"A":6,"B":19},"top_verdict":"WA"}. Task: headline (max 80), one thing that went well, one thing that cost points, one next step (each max 140).
5.6 Strict JSON Output Schemas
{"daily":{"type":"object","additionalProperties":false,"required":["justifications","push"],
 "properties":{
  "justifications":{"type":"array","minItems":3,"maxItems":3,"items":{"type":"object",
    "additionalProperties":false,"required":["slot","text"],
    "properties":{"slot":{"enum":[1,2,3]},"text":{"type":"string","maxLength":140}}}},
  "push":{"type":"object","additionalProperties":false,"required":["title","body"],
    "properties":{"title":{"type":"string","maxLength":40},"body":{"type":"string","maxLength":110}}}}},
 "weekly_note":{"type":"object","additionalProperties":false,"required":["bullets"],
  "properties":{"bullets":{"type":"array","minItems":3,"maxItems":3,"items":{"type":"object",
    "additionalProperties":false,"required":["type","text"],
    "properties":{"type":{"enum":["strength","weakness","action"]},"text":{"type":"string","maxLength":140}}}}}},
 "autopsy":{"type":"object","additionalProperties":false,
  "required":["headline","went_well","cost_points","next_step"],
  "properties":{"headline":{"type":"string","maxLength":80},"went_well":{"type":"string","maxLength":140},
    "cost_points":{"type":"string","maxLength":140},"next_step":{"type":"string","maxLength":140}}}}
5.7 Deterministic Template Fallbacks
• Justification Slot 1: Warm-up on {tag} at {rating}. Build momentum before the core problem. Slot 2: Core drill: {tag} is your weakest tag, {ac}% AC in this band. Slot 3: Stretch: pairs your strong {tag} with weak {tag2} at {rating}.
• Push title/body pool (8 pairs, picked by hash(user_id, date) mod 8), for example Ladder ready / 3 problems queued, focus on {tag}.; streak variants (Day {streak}) used when streak is 3 or more; a streak-at-risk variant used at 20:00 local if no AC yet today.
• Weekly note: Strength: {best} is your top tag. / Weakness: {worst}, mostly {top_verdict} verdicts. / Action: solve 3 {worst} problems near {R}.
• Autopsy: headline Contest recap: {d_rating} rating, then went_well and cost_points built from solved and wrong-attempt counts, next_step Review problem {p} before the next round.
6. Screen-by-Screen UI/UX Wireframe Breakdown
6.1 Design Tokens
Token
Value
Use
bg
#0F1B2D
Scaffold, about 60% of every screen
surface
#172740
Cards, sheets, tooltips
border
#233757
1px card and divider borders (no shadows)
fog
#B8C4D6
Body copy, chart axes and radar grid, inactive icons, secondary surfaces
text
#F1F5F9
Headings, KPIs, problem indices
aqua
#37E0D0
Primary CTA, active tab, streak, AC badge, chart strokes
aquaFill
rgba(55,224,208,0.18)
Chart area fills, AC badge background
wa / tle / mle_re
#F87171 / #FBBF24 / #C084FC
Verdict badges and charts only
Rules: text on an Aqua fill is Navy #0F1B2D; Aqua is never used for paragraphs or large backgrounds (keeps the 10% budget). Spacing scale 4, 8, 12, 16, 24. Radius 12 on cards, 8 on chips, 999 on badges. Minimum tap target 48 dp. Web content max width 720 px, centered.
Typography (Courier New, font-family 'Courier New', Courier, monospace with bundled Cousine first in the fallback list):
Role
Size / line height
Weight
Color
Display (KPIs, wordmark)
28 / 34
Bold
text
H1 (screen titles, problem index like 1420C)
22 / 28
Bold
text
H2 (card titles)
16 / 22
Bold
text
Body
14 / 20
Regular
fog
Caption, badges, chart labels
12 / 16
Regular or Bold
fog
Monospace is wide (about 8.4 px per character at 14 sp), so a 360 dp screen fits roughly 40 characters per line: keep UI strings short, uppercase for labels, no letter-spacing, ellipsize names after 2 lines.
Verdict badges always show letters (AC, WA, TLE, MLE, RE), so color is never the only signal.
6.2 Navigation
Bottom bar on mobile (left rail on web wide layouts) with four tabs: TODAY, STATS, LOOKUP, PROFILE. Active tab: Aqua icon and label; inactive: Fog. The whole app sits behind the sign-in guard.
6.3 Screens
S1 Google Sign-In
• Layout: centered wordmark ClimbCP_ (Display, text, the underscore in Aqua blinking at 1 Hz, static if reduce-motion), tagline in Body/Fog, full-width Aqua button CONTINUE WITH GOOGLE, Caption terms line in Fog.
• States: idle; loading (Navy spinner inside the button); error (AUTH FAILED. TRY AGAIN. in wa red, caption size); offline banner.
• After first sign-in: create profiles row (device time zone), route to Profile with the Add Handle sheet open.
S2 STATS (Cross-Platform Overview)
• Header: H1 STATS, caption SYNCED 4M AGO.
• KPI row, three cards: TOTAL SOLVED (deduplicated, Display), STREAK (Display in Aqua, with d suffix), RATING (Display, MAX {n} caption).
• Platform breakdown: one row per linked handle: platform label, handle, solved count, chip VERIFIED (Aqua outline) or UNVERIFIED (Fog outline). Tap opens TODAY if verified, else the public view.
• Rating chart: line chart, Aqua 2 px stroke with aquaFill area, Fog axes and 40%-opacity gridlines, tooltip on surface; range chips 3M / 1Y / ALL.
• Tag distribution: horizontal bar chart, top 8 tags, Aqua bars, Fog labels.
• Contest countdown card: contest name (H2), STARTS IN 2D 04H 12M with the time in Aqua.
• States: empty (ADD A HANDLE card with Aqua CTA), loading skeletons (flat surface blocks), stale banner when data is older than 6 h, per-platform error row with retry, partial results.
S3 TODAY (Verified Full Analytics and 3-Slot Ladder)
• Gate: no verified handle → locked card with VERIFY A HANDLE (Aqua CTA to S5). Server RLS enforces this even if the UI is bypassed.
• Header: handle switcher (if several verified), streak chip. If eased: Fog-bordered banner RECALIBRATED −100 FOR 48H.
• Ladder: three cards. Each shows SLOT 1 · WARM-UP caption, status badge (PENDING Fog outline, AC Aqua), problem index (H1) with rating, problem name, tag chips (target tag has an Aqua border), a justification of at most 2 lines with a tiny AI or TPL caption, and OPEN PROBLEM. Only the first pending slot gets a filled Aqua button; others use Aqua outline. Unavailable slot: NO MATCH TODAY.
• Weakness radar: 6 to 8 axes (weakest plus strongest tags), value = mastery 0–100, three Fog rings, Aqua 2 px stroke, aquaFill; tapping an axis opens a sheet with attempts, AC rate, average wrong attempts and verdict counts.
• UNEXPLORED chip row: dashed Fog borders.
• Verdict breakdown: stacked horizontal bars for the top 5 weak tags (WA, TLE, MLE/RE colors) with a lettered legend.
• Time-to-AC: histogram with buckets under 5 min, 5–15, 15–30, 30–60, 1–2 h, over 2 h; Aqua bars, dashed Fog median line, caption MEDIAN 18M.
• Weekly Coach’s Note card: header COACH NOTE · W49, three lines prefixed + strength, ! weakness, > action.
• Post-Contest Autopsy card: shown for 7 days after a rated contest; headline plus three short lines.
• States: first sync running (SYNCING 1,240 SUBMISSIONS with progress bar); AI pending (templates shown, no spinner); error with retry.
S4 LOOKUP (Public Primary Analytics)
• Top: platform dropdown (Codeforces active, others SOON), handle field, Aqua LOOKUP button; recent searches stored on device only.
• Result: handle and rank text, KPI trio (RATING, MAX, SOLVED), rating curve, top-8 tag distribution.
• Locked panel (dashed border): FULL ANALYTICS · LOCKED, copy Mistake patterns, daily ladder and coach notes are for the verified owner only. If the handle is one of the user’s own unverified handles, show VERIFY THIS HANDLE; otherwise a caption IS THIS YOU? ADD IT IN PROFILE.
• States: idle, loading with steps (FETCHING PROFILE 1/3), not found, busy (CF IS BUSY. RETRY IN 10S), cached chip (CACHED 12M).
S5 PROFILE and Handle Verification
• Account card: avatar, name, email caption.
• Handles: grouped by platform; row shows handle, status chip, overflow menu (Verify, Remove). Editing a handle is remove plus re-add. ADD HANDLE sheet: platform selector, handle field with format validation, an existence check, then insert as unverified.
• Verification sheet: numbered steps, code box with CLIMB-K7Q2XM in H1 and a COPY button, Aqua countdown 04:59, method toggle PROFILE FIELD | COMPILE ERROR (the latter shows the assigned problem), buttons CHECK NOW (Aqua) and CANCEL. States: waiting, checking, mismatch (CODE NOT FOUND. ATTEMPTS LEFT 4 in red), expired (RESTART), success (Aqua check and VERIFIED).
• Notifications: master toggle, time picker, detected time zone, a permission-denied state with instructions.
• Account: SIGN OUT; DELETE ACCOUNT requires typing DELETE and cascades all rows.
6.4 Accessibility
Fog and Aqua on Navy are both far above 4.5:1 contrast (roughly 9:1 or higher). Respect reduce-motion, support text scaling to 130% with wrapping, add semantic labels to every chart (a text summary of the series), and never rely on color alone.
7. Phased Milestone Roadmap and Final Agent Execution Prompt
7.1 Roadmap
Phase
Focus
Main deliverables
Exit criteria
1
Foundation, theme, auth, public lookup
Monorepo, Flutter shell and tokens, Supabase schema and RLS, Google sign-in, Codeforces adapter, acquire_slot, Lookup and Profile (unverified handles)
Sign-in works on Android and web; public lookup shows primary analytics; RLS tests pass
2
Verification and sync pipeline
Both verification methods, job queue, full and incremental sync, solves, streaks, Stats screen, dedup totals
A real handle verifies and syncs; second user cannot read its private rows; syncs resume without duplicates
3
Engine, ladder, retention
Weakness engine, ladder generator, recalibration, Today screen with template text, FCM push, contest countdown
Same fixture and date always gives the identical ladder; all state-machine transitions tested; push arrives at the chosen local hour
4
Silent AI, polish, release
LLM client and fallbacks, coach note, autopsy, AI daily copy, accessibility, delete-account, release builds
App fully works with every LLM disabled; fault-injected 429s fall back to templates; CI green
Suggested pacing for a solo student developer: about two weeks per phase.
7.2 Final Agent Execution Prompt (copy and paste into your coding agent, attach this document)
ROLE: You are a senior Flutter + TypeScript + PostgreSQL engineer building ClimbCP
(com.climbcp.app) from the attached 'ClimbCP: System Architecture & Master Build
Specification'. The spec is the single source of truth. If something is ambiguous,
choose the simplest option consistent with the spec, record it in /docs/decisions.md,
and continue.

NON-NEGOTIABLES
1. $0 infrastructure: Flutter, Supabase free tier, FCM, GitHub Actions, free open-weight
   LLMs. No paid services or SDKs.
2. No chat UI anywhere. The LLM runs only in background workers and only produces text
   for structured cards.
3. All scoring, ranking and problem selection are deterministic pure functions with unit
   tests and fixtures. The LLM never picks problems or computes numbers.
4. Never ask for or store passwords, API secrets or cookies. Ownership is proven only by
   the challenge flow in spec section 3.
5. Access control lives in Postgres RLS (spec 2.3). Security never depends on the UI.
   Write automated RLS tests proving: user B cannot read user A's private rows, and an
   unverified handle exposes public data only.
6. Codeforces is called only through acquire_slot (global 1 request per 2.1 s).
7. Typography is Courier New with the bundled fallback; colors come only from the token
   table in spec 6.1. No other fonts or accent colors.
8. Secrets live in env vars or GitHub Secrets. The service role key never ships in the app.

WORKING RULES
- Work on ONE phase at a time. Do not start the next until I reply 'PROCEED PHASE N'.
- Before coding a phase, output a short plan: files, migrations, tests. Then implement.
- Small commits; every commit builds and passes tests. Pin dependency versions.
- Do not add features that are not in the spec.
- At the end of each phase report: what was built, how to run it, test results,
  deviations from the spec, open questions.

PHASE 1 - Foundation, Theme, Auth, Public Lookup
Build: monorepo layout (spec 1.3); Flutter app with theme tokens, bundled fallback font,
4-tab shell and auth guard; Supabase migrations for every table in 2.1 and every policy
in 2.3; Google sign-in and profile creation; Profile screen with add and remove handle
(unverified only); PlatformAdapter interface plus Codeforces adapter (profile, rating
history, problem catalog, contests); acquire_slot SQL function; Edge Function
lookup-handle with the TTL cache from 2.2; Lookup screen S4 with primary analytics and
the locked panel; problemset-refresh and keepalive workflows.
Exit: sign-in works on Android and web; public lookup shows rating, max, solved, tag bars
and rating curve; RLS tests and theme golden tests pass.

PHASE 2 - Verification and Sync Pipeline
Build: start-verification and check-verification (profile field and compile error), full
state machine and ownership transfer (3.1-3.2); jobs queue with claim, reaper and dedup
(5.2); sync-drain workflow; full_sync and incremental_sync into submissions; solves
derivation (time_to_ac, wrong_before_ac); streaks; Stats screen S2 with deduplicated
totals (4.6); verification sheet in Profile S5.
Exit: verifying a real handle flips it to verified and triggers a sync; private tables
fill; a second account cannot read them; interrupted syncs resume without duplicates;
unit tests for dedup and streak logic pass.

PHASE 3 - Engine, Ladder, Retention
Build: effective rating and band (4.1); tag weakness, mastery, strong and unexplored
classification (4.2); problem filters and ladder generator with seeded PRNG, fallbacks
and cold start (4.3-4.4); recalibration state machine (4.5); Today screen S3 with radar,
verdict, time-to-AC and unexplored widgets using template text; FCM registration, push
worker with template copy, contest countdown; per-user local-time scheduling.
Exit: golden-file tests prove the same fixture and date give an identical ladder; every
state-machine transition is tested; a push arrives on Android at the configured hour.

PHASE 4 - Silent AI, Polish, Release
Build: LLM client with provider chain, schema validation, numeric guard, 429 handling,
cache and daily caps (5.3); daily, weekly_note and autopsy jobs with the exact prompts and
schemas (5.5-5.6); Coach Note and Autopsy cards; template-to-AI upgrade job; accessibility
pass (6.4); empty and error states on every screen; delete-account cascade; release builds
(Android AAB, web on a free static host); README that gets a new developer running in
under 30 minutes.
Exit: with all providers disabled the app still works fully on templates; with one
provider enabled outputs pass schema and numeric guards; a fault-injection test with
forced 429s falls back cleanly; lint, unit tests and RLS tests are green in CI.

START NOW: read the spec, then post the plan for PHASE 1.
7.3 Assumptions and Open Risks to Confirm
• Stack choice: Flutter + Supabase was chosen over Firebase because Cloud Functions and Scheduler need a billing account. If you prefer Firebase, expect to move scheduled jobs onto the same GH Actions workers and rebuild the access rules as separate Firestore collections.
• iOS: App Store distribution and APNs need a paid Apple developer account; treat iOS as optional after Android and Web ship.
• Verification code: implemented as CLIMB- plus 6 random characters (10 to 12 characters total with the prefix), slightly longer than the 4-digit example to avoid collisions.
• Popularity floors: solved_count ≥ 500 is enforced for Slot 3 as specified; Slots 1 and 2 use 200 (configurable) because the 500 floor starves low rating bands of tag variety.
• Unofficial sources: AtCoder, LeetCode, VJudge and CSES have no stable official APIs. Review each site’s terms before building those adapters; CSES stays count-only and unverified.
• Free-tier drift: Supabase, GitHub Actions and free LLM quotas change. Every limit in this document should be re-checked at the start of Phase 1, and all provider limits live in env vars rather than code.
