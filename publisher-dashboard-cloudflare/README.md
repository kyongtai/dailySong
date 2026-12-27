# MORO WAVES dashboard status API (Cloudflare Worker + D1)

This Worker replaces Vercel Blob for the single live dashboard status record. It preserves the existing JSON payload and Bearer secret used by Auto Publisher.

## 1. Create the D1 database

In Cloudflare Dashboard:
1. Open **Workers & Pages → D1 SQL Database**.
2. Create a database named `moro-waves-dashboard-status`.
3. Copy its Database ID into `wrangler.toml`, replacing `PASTE_D1_DATABASE_ID_HERE`.
4. Open the database's Console and run the SQL in `migrations/0001_dashboard_status.sql`.

## 2. Create the Worker

Create a Worker named `moro-waves-dashboard-status` and deploy the contents of `src/index.js` (or connect this folder using Wrangler).
Add a D1 binding:
- Variable name: `DB`
- Database: `moro-waves-dashboard-status`

Add a Worker secret:
- Name: `DASHBOARD_AGENT_SECRET`
- Value: the same dashboard connection key already stored by MORO WAVES Auto Publisher. Do not put the value in GitHub.

Enable its `workers.dev` address. Check:
- `GET https://<worker-host>/health` returns `{"ok":true,...}`
- `GET https://<worker-host>/status` returns a status object.

## 3. Connect the Vercel dashboard

In the Vercel project `moro-waves-dashboard`, add this environment variable to Production, Preview, and Development:
- `DASHBOARD_STATUS_WORKER_URL` = the Worker base URL, without a trailing slash.

Redeploy the Vercel project after adding the variable. The Vercel API routes proxy to this Worker; the browser continues to use the same `/api/status` endpoint, and the Mac app continues to post to `/api/heartbeat`.

## Security and data

- The heartbeat endpoint requires the existing Bearer secret.
- The read-only status endpoint intentionally remains public, matching the existing dashboard behavior.
- The old Vercel Blob store is not deleted. Keep it intact until the D1-backed dashboard is verified.
