/**
 * NovaTV sync worker — cross-device sync for families.
 *
 * Endpoints:
 *   POST /family                     -> create a family, returns { familyKey }
 *   GET  /family/:key/favorites      -> list favorites
 *   PUT  /family/:key/favorites      -> batch upsert/remove favorites
 *   GET  /family/:key/progress       -> list watch progress
 *   PUT  /family/:key/progress       -> batch upsert progress
 *
 * The family key is the only credential. It is generated server-side as a
 * 256-bit random value; treat it like a password within the household.
 */

const JSON_HEADERS = { "content-type": "application/json; charset=utf-8" };

function json(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: JSON_HEADERS });
}

function error(message, status = 400) {
  return json({ error: message }, status);
}

function familyKeyValid(key) {
  return typeof key === "string" && /^[A-Za-z0-9_-]{32,64}$/.test(key);
}

async function familyExists(env, key) {
  const row = await env.DB.prepare(
    "SELECT family_key FROM families WHERE family_key = ?",
  ).bind(key).first();
  return row != null;
}

function generateKey() {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replaceAll("=", "");
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const parts = url.pathname.split("/").filter(Boolean);

    try {
      // POST /family — create
      if (request.method === "POST" && parts.length === 1 && parts[0] === "family") {
        const key = generateKey();
        await env.DB.prepare(
          "INSERT INTO families (family_key, created_at) VALUES (?, ?)",
        ).bind(key, Date.now()).run();
        return json({ familyKey: key }, 201);
      }

      // /family/:key/<resource>
      if (parts.length === 3 && parts[0] === "family") {
        const key = parts[1];
        const resource = parts[2];
        if (!familyKeyValid(key)) return error("clé de famille invalide", 403);
        if (!(await familyExists(env, key))) {
          return error("famille inconnue", 404);
        }

        if (resource === "favorites") {
          if (request.method === "GET") return await listFavorites(env, key);
          if (request.method === "PUT") return await putFavorites(env, key, request);
        }
        if (resource === "progress") {
          if (request.method === "GET") return await listProgress(env, key);
          if (request.method === "PUT") return await putProgress(env, key, request);
        }
        return error("ressource inconnue", 404);
      }

      if (url.pathname === "/health") return json({ ok: true });
      return error("route inconnue", 404);
    } catch (e) {
      return error(`erreur interne: ${e.message}`, 500);
    }
  },
};

async function listFavorites(env, key) {
  const { results } = await env.DB.prepare(
    "SELECT account_ref, type, stream_id, added_at FROM favorites WHERE family_key = ?",
  ).bind(key).all();
  return json({ favorites: results });
}

async function putFavorites(env, key, request) {
  const body = await request.json().catch(() => null);
  if (!body || !Array.isArray(body.changes)) {
    return error("format attendu: { changes: [...] }");
  }
  const statements = [];
  for (const c of body.changes.slice(0, 500)) {
    if (!c.accountRef || !c.type || !c.streamId) continue;
    if (c.action === "remove") {
      statements.push(
        env.DB.prepare(
          "DELETE FROM favorites WHERE family_key = ? AND account_ref = ? AND type = ? AND stream_id = ?",
        ).bind(key, c.accountRef, c.type, c.streamId),
      );
    } else {
      statements.push(
        env.DB.prepare(
          `INSERT INTO favorites (family_key, account_ref, type, stream_id, added_at)
           VALUES (?, ?, ?, ?, ?)
           ON CONFLICT (family_key, account_ref, type, stream_id) DO NOTHING`,
        ).bind(key, c.accountRef, c.type, c.streamId, Date.now()),
      );
    }
  }
  if (statements.length > 0) await env.DB.batch(statements);
  return json({ applied: statements.length });
}

async function listProgress(env, key) {
  const { results } = await env.DB.prepare(
    `SELECT account_ref, type, stream_id, position_ms, duration_ms, updated_at
     FROM progress WHERE family_key = ?
     ORDER BY updated_at DESC LIMIT 500`,
  ).bind(key).all();
  return json({ progress: results });
}

async function putProgress(env, key, request) {
  const body = await request.json().catch(() => null);
  if (!body || !Array.isArray(body.items)) {
    return error("format attendu: { items: [...] }");
  }
  const statements = [];
  for (const p of body.items.slice(0, 200)) {
    if (!p.accountRef || !p.type || !p.streamId) continue;
    // Last-write-wins: ignore updates older than what we already store.
    statements.push(
      env.DB.prepare(
        `INSERT INTO progress (family_key, account_ref, type, stream_id, position_ms, duration_ms, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (family_key, account_ref, type, stream_id)
         DO UPDATE SET position_ms = excluded.position_ms,
                       duration_ms = excluded.duration_ms,
                       updated_at = excluded.updated_at
         WHERE excluded.updated_at > progress.updated_at`,
      ).bind(
        key,
        p.accountRef,
        p.type,
        p.streamId,
        Math.max(0, p.positionMs | 0),
        Math.max(0, p.durationMs | 0),
        p.updatedAt || Date.now(),
      ),
    );
  }
  if (statements.length > 0) await env.DB.batch(statements);
  return json({ applied: statements.length });
}
