REKA INDIA — AGRICULTURE RESEARCH PLANNER v6

Main app: index.html
Config: config.js (Supabase URL + anon/public key only)
PWA: sw.js, manifest.webmanifest, icon-192.png, icon-512.png, icon-maskable-512.png
Database: reka_supabase_schema.sql (fresh install), then reka_v6_schema.sql (upgrade)
Push: supabase/functions/notify-team/index.ts
Setup: SUPABASE_SETUP_V6.md

Important:
- Members can edit assigned trials, but only admins can create/delete trials or manage access.
- Admin audit log captures shared record changes and before/after snapshots.
- Login/logout activity and last-seen presence are available to admins.
- Closed-app push requires VAPID keys, Edge Function deployment, HTTPS and device permission.
- Excel excludes task/trial sheets. Photos are delivered as a separate ZIP; the workbook contains photo index and graph-ready data, not embedded native Excel charts/images.
- Existing sync still uses last-write-wins. Audit history helps recover changes but does not replace conflict resolution.
