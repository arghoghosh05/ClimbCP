# ClimbCP

ClimbCP is a competitive programming analytics and daily problem ladder app for Codeforces. Most platforms dump raw submission logs and basic solved counts. ClimbCP uses deterministic math to map your exact strengths and weak spots inside your active rating band, then builds a daily practice ladder so you grow without getting stuck.

No chat boxes. No paid token bills. A silent background AI layer writes short coaching notes and daily reminders from your real stats.

## What ClimbCP Does

* **Tag Mastery & Weakness Scoring:** Groups Codeforces submissions by algorithm tag and problem rating. It weighs solve rate, wrong attempts before AC, verdict patterns (`WA`, `TLE`, `MLE`, `RE`), and recency decay, while marking low-sample tags as unexplored instead of guessing.
* **3-Slot Daily Problem Ladder:** Generates three targeted problems each day from a cached problemset:
  * **Slot 1 (Warm-up):** `R - 100` to `R` on a moderately weak tag with recent `WA` or `TLE` friction to build momentum.
  * **Slot 2 (Core Skill Builder):** `R` to `R + 100` on your top weak tag inside your active rating band.
  * **Slot 3 (Stretch Challenge):** `R + 150` to `R + 250` pairing a strong tag with a weak tag on high-solve-count problems.
* **Stall Recalibration:** Lowers the target rating band by `100` for `48` hours if you miss or fail the core slot three days in a row.
* **Silent Background Insights:** Sends compact JSON metric summaries to free open-weight models in scheduled jobs to generate weekly coaching notes, post-contest breakdowns, problem fit reasons, and varied push notification copy. Deterministic fallbacks keep things running if a free rate limit hits.
* **Streaks & Push Reminders:** Tracks daily consistency, upcoming contests, and scheduled study nudges.

## Architecture & Budget

* **Zero Chat Interface:** Users read clean analytics cards, verdict breakdowns, and daily problem ladders rather than prompting an assistant.
* **$0 Target Stack:** Built around free-tier hosting, push notifications, cached Codeforces API syncs (respecting rate limits), and free open-weight inference endpoints during background runs.
* **Multi-Platform Roadmap:** Starts on Codeforces with plans for mobile, web, and extra judges like AtCoder later.
