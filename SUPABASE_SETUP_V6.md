# REKA Planner v6 — deployment and Supabase setup

## Included changes
- Members can edit trials assigned to them; members cannot create or delete trials. Admins retain full trial and access management.
- `reka_audit` records every shared record insert/update/delete with actor, timestamp, before/after snapshots. Admins can inspect the changed fields.
- `reka_activity` records login/logout events; `reka_presence` tracks last-seen activity while the app is visible.
- Push subscription support, service-worker push display and a Supabase Edge Function (`notify-team`).
- Excel export contains Observations, Summary, Graph data and a Photo index; task and trial-register sheets are removed. Download observation photos separately as a ZIP because the current lightweight XLSX writer cannot embed binary image objects as native Excel drawings.
- Fixed PWA icon format/name mismatch; use the generated PNG files.

## 1. Supabase migration
1. Back up your current database first.
2. Open Supabase Dashboard → SQL Editor.
3. Run the existing `reka_supabase_schema.sql` if this is a fresh project.
4. Run `reka_v6_schema.sql` to add member trial-edit permissions, audit, presence and push tables.
5. Confirm `reka_records` and `reka_access` remain in the `supabase_realtime` publication.

The SQL migration intentionally gives Members UPDATE permission for assigned trial records, but not INSERT or DELETE permission for trial records. Admin-only RLS protects audit and activity views.

## 2. Configure app connection
Edit `config.js` with your Supabase Project URL and anon/public key:

```js
window.REKA_CONFIG={url:"https://YOUR-PROJECT.supabase.co",key:"YOUR-ANON-PUBLIC-KEY"};
```

Never put the `service_role` key in browser files.

## 3. Configure closed-app Web Push
Web Push requires VAPID keys and HTTPS. On a trusted computer with Node.js, generate keys with:

```bash
npx web-push generate-vapid-keys
```

In Supabase SQL Editor, store the PUBLIC key only:

```sql
insert into public.reka_push_config(public_key) values ('YOUR_VAPID_PUBLIC_KEY');
```

In Supabase → Edge Functions → Secrets, set:
- `VAPID_PUBLIC_KEY` = same public key
- `VAPID_PRIVATE_KEY` = private key (never put it in the app or SQL table)
- `VAPID_SUBJECT` = `mailto:admin@yourdomain.com`
- `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (Supabase project values; service role only as an Edge Function secret)

Deploy `supabase/functions/notify-team/index.ts` as the function named `notify-team`. The app's “Enable closed-app push” button creates a device subscription. The function sends update notifications to other subscribed users.

Push support depends on browser/device support, user permission, HTTPS and OS notification settings. iOS requires an installed Home Screen web app on supported iOS versions. It cannot guarantee delivery if the OS/browser blocks notifications.

## 4. Host the folder over HTTPS
Upload the complete project folder to Netlify, Cloudflare Pages, Vercel or another HTTPS static host. Do not upload only `index.html`; the app needs `config.js`, `sw.js`, manifest, icons and SQL/function setup files. Set Supabase Authentication → URL Configuration → Site URL to the deployed address.

## 5. User roles
- Administrator: all trials, create/delete trials, approve users, manage roles and inspect activity/audit history.
- Member: edit trials they are assigned to, add observations and manage tasks for assigned trials.
- Viewer: read-only access to assigned trials.
- Pending: no access until approved.

For Members, set `reka_access.trials` to the trial IDs they may access. A NULL value means all trials, so use an explicit array for restricted access.

## 6. Export behaviour
The Excel workbook now contains observation rows, statistical summary, graph-ready data and a photo index. Actual photos are downloaded separately in `REKA_observation_photos_YYYY-MM-DD.zip` to avoid corrupting the workbook with oversized base64 cells. The app's on-screen bar and trend graphs remain available; the workbook's Graph data sheet is the source data for recreating those graphs in Excel.

## 7. Synchronisation limitation
The app's existing record sync is still a last-write-wins upsert model. Audit history preserves previous versions, but the app does not yet provide an interactive field-level merge screen for simultaneous edits. Avoid editing the same trial simultaneously until a future optimistic-concurrency migration is added. Test with two accounts/devices before team-wide rollout.
