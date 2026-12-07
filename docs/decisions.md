# Phase 1 Decisions

- Spec 2.3 enables RLS with one multi-table ALTER TABLE. Postgres requires one statement per table, so Phase 1 uses one `ALTER TABLE ... ENABLE ROW LEVEL SECURITY` statement per table.
- Every Edge Function validates the caller JWT and rejects anonymous calls; lookup-handle also emits CORS headers.
- The rate_limiter seed migration inserts `codeforces` with `now()`.
- Supabase default authenticated and anon privileges are revoked or narrowed; authenticated receives only table privileges needed by explicit RLS policies, and anon receives no table or function privileges.
- The app receives only `SUPABASE_URL` and `SUPABASE_ANON_KEY` through `app/.env.app.local`.
- Google sign-in is implemented through Supabase OAuth for Android and web, using the configured OAuth redirect/deep link.
- `flutter_timezone` is an extra package used only to submit the device IANA timezone during first profile creation.
- The public lookup `problemCatalogMissing` output flag is an additional UI-safe boolean when the problem catalog is empty.
- Phase 2 adds `profiles.last_seen_at` to support the spec's owner visibility TTL.
- The queue uses the existing `jobs.status` column with `completed` and `dead` states in addition to the spec's queued/running states.
- The Phase 2 streak queue job is added as `streak`, as required for hourly local-midnight recalculation.
- Canonical dedupe in the Flutter Stats screen is the first implementation of the 4.6 heuristic: normalized names are keys, with cross-platform exact-name dedupe and planned contest-ID proximity handling.
- Phase 3 Slice 1 adds `daily_ladders.created_at` so engine writes can mark only ladder problems solved by an AC submitted after that slot was created. `get_sync_status` now includes the active job status for the Today UI; `get_today_summary` computes solved-today counts using the profile's timezone on the server.
- `request_ladder` is an authenticated owner/verified-handle RPC that enqueues engine then ladder work; `enqueue_phase3_ladders` and its hourly pg_cron schedule fill missing local-day ladders at 04:00. Engine and ladder result writes use service-role-only SECURITY DEFINER RPCs that lock and recheck verified status.
- The ladder PRNG is seeded from SHA-256 of `user_id|local_date` and uses xorshift32 to select from the ranked top eight. The spec fixes the seed but not the PRNG algorithm; this deterministic implementation is covered by rerun tests.
- `url_launcher` is pinned for opening Codeforces problem links from Today. `TodayScreen` accepts a clock function to test sync and ladder timeout states without waiting five minutes; production defaults to `DateTime.now`.
