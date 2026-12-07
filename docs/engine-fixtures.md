# Weakness fixture calculations

The worker fixture is `shared/fixtures/engine/weakness.json`; `now` is
2026-12-07 12:00 UTC and the active band is [1000, 1400]. Problems p1–p4
have attempts in the band. Three have an AC, so the band-wide rate is
`ā = 3 / 4 = 0.75`. CE and OTHER rows are ignored.

| Tag | n | s | Smoothed a | Wrong sum / w | Recency numerator / denominator / u | W | Status |
|---|---:|---:|---:|---:|---|---:|---|
| math | 3 | 2 | `(2 + 2×0.75)/(3+2) = 0.7` | `5 / 3 / 5 = 0.333333333333` | `0.933032991537 / 2.245285387893 = 0.415552070382` | `100×(0.5×0.3 + 0.3×0.333333333333 + 0.2×0.415552070382) = 33.311041407635` | scored |
| dp | 3 | 2 | `(2 + 2×0.75)/(3+2) = 0.7` | `4 / 3 / 5 = 0.266666666667` | `0.933032991537 / 2.722445356327 = 0.342718721376` | `100×(0.5×0.3 + 0.3×0.266666666667 + 0.2×0.342718721376) = 29.854374427522` | scored |
| greedy | 2 | 2 | — | — | — | — | unexplored |
| geometry | 1 | 1 | — | — | — | — | unexplored |

For math, the three last-attempt ages are 30, 9, and 3 days, giving recency
weights `0.5`, `0.812252396356`, and `0.933032991537`. For dp they are 9, 3,
and 1 days, giving `0.812252396356`, `0.933032991537`, and
`0.977159968434`. The fixture expects math verdict counts WA=4/TLE=1 and
friction14=4; dp expects WA=3/TLE=1 and friction14=4. When no tag satisfies
the strong-tag threshold, dp is the highest-mastery fallback.
