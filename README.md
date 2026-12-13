# Trust-In-Med-
تطبيق يحتوي علا جميع محاضرات والجداول اليومية للحضور

Trust in Med — Batch 11 medical cohort platform (schedule, lectures,
attendance, announcements, results). Live: https://trust-in-med.vercel.app

## Develop
- `index.html` — the whole app (single file, Arabic RTL).
- `sw.js` — service worker (build id must match `TIM_BUILD_ID`).
- SQL migrations are numbered; the latest is SQL #51
  (`tim_audit51_fixes.sql`), run manually in Supabase after #50.
  SQL files are not deployed (see `.vercelignore`).

## Test
```sh
npm test   # node --test rep-*.test.js (simulation, not phone proof)
```
CI runs the same suite on every push (`.github/workflows/test.yml`).
