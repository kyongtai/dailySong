const DEFAULT_STATUS = {
  macOnline: false,
  status: "Mac 연결 대기",
  progress: 0,
  tracks: [],
  steps: [],
  logs: []
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" }
  });
}

function normalize(body) {
  return {
    updatedAt: new Date().toISOString(),
    status: String(body.status || "").slice(0, 500),
    stage: String(body.stage || "").slice(0, 120),
    detail: String(body.detail || "").slice(0, 500),
    jobTitle: String(body.jobTitle || "MORO WAVES Publisher").slice(0, 160),
    progress: Math.max(0, Math.min(100, Number(body.progress) || 0)),
    progressLabel: String(body.progressLabel || "").slice(0, 120),
    elapsed: String(body.elapsed || "").slice(0, 120),
    isRunning: !!body.isRunning,
    googleConnected: !!body.googleConnected,
    channelName: String(body.channelName || "").slice(0, 160),
    lastRunAt: body.lastRunAt || null,
    nextRunAt: body.nextRunAt || null,
    tracks: Array.isArray(body.tracks) ? body.tracks.slice(0, 30).map(t => ({
      title: String(t.title || "").slice(0, 180),
      state: String(t.state || "").slice(0, 60)
    })) : [],
    steps: Array.isArray(body.steps) ? body.steps.slice(0, 5).map(s => ({
      state: String(s.state || "").slice(0, 30),
      detail: String(s.detail || "").slice(0, 180)
    })) : [],
    logs: Array.isArray(body.logs) ? body.logs.slice(-40).map(x => ({
      message: String(x.message || "").slice(0, 500),
      time: String(x.time || "").slice(0, 40)
    })) : []
  };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/health" && request.method === "GET") {
      return json({ ok: true, service: "moro-waves-dashboard-status" });
    }

    if (url.pathname === "/status" && request.method === "GET") {
      try {
        const row = await env.DB.prepare(
          "SELECT payload, updated_at FROM dashboard_status WHERE id = 1"
        ).first();
        if (!row) return json({ status: DEFAULT_STATUS });
        const status = JSON.parse(row.payload);
        const age = Date.now() - new Date(status.updatedAt || row.updated_at).getTime();
        const presence = await env.DB.prepare("SELECT active_until, publisher_seen_at FROM dashboard_presence WHERE id = 1").first();
        // Mac presence is independent of whether the web dashboard is open.
        // The Mac app sends a lightweight authenticated ping every 60 seconds.
        const publisherActive = !!presence && Number(presence.publisher_seen_at) > Date.now() - 150 * 1000;
        status.macOnline = publisherActive;
        return json({ status });
      } catch (error) {
        return json({ error: "Status unavailable", detail: String(error?.message || error).slice(0, 200) }, 500);
      }
    }

    if (url.pathname === "/presence" && request.method === "POST") {
      try {
        const until = Date.now() + 45 * 1000;
        await env.DB.prepare(
          "INSERT INTO dashboard_presence (id, active_until) VALUES (1, ?) " +
          "ON CONFLICT(id) DO UPDATE SET active_until = excluded.active_until"
        ).bind(until).run();
        return json({ ok: true, activeUntil: until });
      } catch (error) {
        return json({ error: "Presence update failed", detail: String(error?.message || error).slice(0, 200) }, 500);
      }
    }

    if (url.pathname === "/dashboard-active" && request.method === "GET") {
      try {
        const row = await env.DB.prepare("SELECT active_until FROM dashboard_presence WHERE id = 1").first();
        const active = !!row && Number(row.active_until) > Date.now();
        if (active) {
          await env.DB.prepare("UPDATE dashboard_presence SET publisher_seen_at = ? WHERE id = 1").bind(Date.now()).run();
        }
        return json({ active });
      } catch (error) {
        return json({ error: "Presence check failed", detail: String(error?.message || error).slice(0, 200) }, 500);
      }
    }

    if (url.pathname === "/ping" && request.method === "POST") {
      const expected = env.DASHBOARD_AGENT_SECRET;
      if (!expected || request.headers.get("authorization") !== `Bearer ${expected}`) {
        return json({ error: "Unauthorized" }, 401);
      }
      try {
        await env.DB.prepare(
          "INSERT INTO dashboard_presence (id, active_until, publisher_seen_at) VALUES (1, 0, ?) " +
          "ON CONFLICT(id) DO UPDATE SET publisher_seen_at = excluded.publisher_seen_at"
        ).bind(Date.now()).run();
        return json({ ok: true, publisherSeenAt: Date.now() });
      } catch (error) {
        return json({ error: "Presence update failed", detail: String(error?.message || error).slice(0, 200) }, 500);
      }
    }

    if (url.pathname === "/heartbeat" && request.method === "POST") {
      const expected = env.DASHBOARD_AGENT_SECRET;
      if (!expected || request.headers.get("authorization") !== `Bearer ${expected}`) {
        return json({ error: "Unauthorized" }, 401);
      }
      let body;
      try { body = await request.json(); }
      catch { return json({ error: "Invalid JSON" }, 400); }
      if (!body || typeof body !== "object" || Array.isArray(body)) {
        return json({ error: "Invalid payload" }, 400);
      }
      try {
        const safe = normalize(body);
        await env.DB.prepare(
          "INSERT INTO dashboard_status (id, payload, updated_at) VALUES (1, ?, ?) " +
          "ON CONFLICT(id) DO UPDATE SET payload = excluded.payload, updated_at = excluded.updated_at"
        ).bind(JSON.stringify(safe), safe.updatedAt).run();
        return json({ ok: true, updatedAt: safe.updatedAt });
      } catch (error) {
        return json({ error: "Status storage failed", detail: String(error?.message || error).slice(0, 200) }, 500);
      }
    }

    return json({ error: "Not found" }, 404);
  }
};
