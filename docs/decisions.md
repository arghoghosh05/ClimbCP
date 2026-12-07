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
