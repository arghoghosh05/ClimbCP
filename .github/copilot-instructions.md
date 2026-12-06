## NON-NEGOTIABLES
1. $0 infrastructure: Flutter, Supabase free tier, FCM, GitHub Actions, free open-weight LLMs. No paid services or SDKs.
2. No chat UI anywhere. The LLM runs only in background workers and only produces text for structured cards.
3. All scoring, ranking and problem selection are deterministic pure functions with unit tests and fixtures. The LLM never picks problems or computes numbers.
4. Never ask for or store passwords, API secrets or cookies. Ownership is proven only by the challenge flow in spec section 3.
5. Access control lives in Postgres RLS (spec 2.3). Security never depends on the UI. Write automated RLS tests proving: user B cannot read user A's private rows, and an unverified handle exposes public data only.
6. Codeforces is called only through acquire_slot (global 1 request per 2.1 s).
7. Typography is Courier New with the bundled fallback; colors come only from the token table in spec 6.1. No other fonts or accent colors.
8. Secrets live in env vars or GitHub Secrets. The service role key never ships in the app.

## WORKING RULES
Work on ONE phase at a time. Do not start the next until I reply 'PROCEED PHASE N'.
Before coding a phase, output a short plan: files, migrations, tests. Then implement.
Small commits; every commit builds and passes tests. Pin dependency versions.
Do not add features that are not in the spec.
At the end of each phase report: what was built, how to run it, test results, deviations from the spec, open questions.
