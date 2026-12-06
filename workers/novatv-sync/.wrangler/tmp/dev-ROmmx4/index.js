var __defProp = Object.defineProperty;
var __name = (target, value) => __defProp(target, "name", { value, configurable: true });

// src/index.js
var JSON_HEADERS = { "content-type": "application/json; charset=utf-8" };
function json(data, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: JSON_HEADERS });
}
__name(json, "json");
function error(message, status = 400) {
  return json({ error: message }, status);
}
__name(error, "error");
function familyKeyValid(key) {
  return typeof key === "string" && /^[A-Za-z0-9_-]{32,64}$/.test(key);
}
__name(familyKeyValid, "familyKeyValid");
async function familyExists(env, key) {
  const row = await env.DB.prepare(
    "SELECT family_key FROM families WHERE family_key = ?"
  ).bind(key).first();
  return row != null;
}
__name(familyExists, "familyExists");
function generateKey() {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}
__name(generateKey, "generateKey");
var src_default = {
  async fetch(request, env) {
    const url = new URL(request.url);
    const parts = url.pathname.split("/").filter(Boolean);
    try {
      if (request.method === "POST" && parts.length === 1 && parts[0] === "family") {
        const key = generateKey();
        await env.DB.prepare(
          "INSERT INTO families (family_key, created_at) VALUES (?, ?)"
        ).bind(key, Date.now()).run();
        return json({ familyKey: key }, 201);
      }
      if (parts.length === 3 && parts[0] === "family") {
        const key = parts[1];
        const resource = parts[2];
        if (!familyKeyValid(key)) return error("cl\xE9 de famille invalide", 403);
        if (!await familyExists(env, key)) {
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
  }
};
async function listFavorites(env, key) {
  const { results } = await env.DB.prepare(
    "SELECT account_ref, type, stream_id, added_at FROM favorites WHERE family_key = ?"
  ).bind(key).all();
  return json({ favorites: results });
}
__name(listFavorites, "listFavorites");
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
          "DELETE FROM favorites WHERE family_key = ? AND account_ref = ? AND type = ? AND stream_id = ?"
        ).bind(key, c.accountRef, c.type, c.streamId)
      );
    } else {
      statements.push(
        env.DB.prepare(
          `INSERT INTO favorites (family_key, account_ref, type, stream_id, added_at)
           VALUES (?, ?, ?, ?, ?)
           ON CONFLICT (family_key, account_ref, type, stream_id) DO NOTHING`
        ).bind(key, c.accountRef, c.type, c.streamId, Date.now())
      );
    }
  }
  if (statements.length > 0) await env.DB.batch(statements);
  return json({ applied: statements.length });
}
__name(putFavorites, "putFavorites");
async function listProgress(env, key) {
  const { results } = await env.DB.prepare(
    `SELECT account_ref, type, stream_id, position_ms, duration_ms, updated_at
     FROM progress WHERE family_key = ?
     ORDER BY updated_at DESC LIMIT 500`
  ).bind(key).all();
  return json({ progress: results });
}
__name(listProgress, "listProgress");
async function putProgress(env, key, request) {
  const body = await request.json().catch(() => null);
  if (!body || !Array.isArray(body.items)) {
    return error("format attendu: { items: [...] }");
  }
  const statements = [];
  for (const p of body.items.slice(0, 200)) {
    if (!p.accountRef || !p.type || !p.streamId) continue;
    statements.push(
      env.DB.prepare(
        `INSERT INTO progress (family_key, account_ref, type, stream_id, position_ms, duration_ms, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (family_key, account_ref, type, stream_id)
         DO UPDATE SET position_ms = excluded.position_ms,
                       duration_ms = excluded.duration_ms,
                       updated_at = excluded.updated_at
         WHERE excluded.updated_at > progress.updated_at`
      ).bind(
        key,
        p.accountRef,
        p.type,
        p.streamId,
        Math.max(0, p.positionMs | 0),
        Math.max(0, p.durationMs | 0),
        p.updatedAt || Date.now()
      )
    );
  }
  if (statements.length > 0) await env.DB.batch(statements);
  return json({ applied: statements.length });
}
__name(putProgress, "putProgress");

// ../../../../.nvm/versions/node/v24.22.3/lib/node_modules/wrangler/templates/middleware/middleware-ensure-req-body-drained.ts
var drainBody = /* @__PURE__ */ __name(async (request, env, _ctx, middlewareCtx) => {
  try {
    return await middlewareCtx.next(request, env);
  } finally {
    try {
      if (request.body !== null && !request.bodyUsed) {
        const reader = request.body.getReader();
        while (!(await reader.read()).done) {
        }
      }
    } catch (e) {
      console.error("Failed to drain the unused request body.", e);
    }
  }
}, "drainBody");
var middleware_ensure_req_body_drained_default = drainBody;

// ../../../../.nvm/versions/node/v24.22.3/lib/node_modules/wrangler/templates/middleware/middleware-miniflare3-json-error.ts
function reduceError(e) {
  return {
    name: e?.name,
    message: e?.message ?? String(e),
    stack: e?.stack,
    cause: e?.cause === void 0 ? void 0 : reduceError(e.cause)
  };
}
__name(reduceError, "reduceError");
var jsonError = /* @__PURE__ */ __name(async (request, env, _ctx, middlewareCtx) => {
  try {
    return await middlewareCtx.next(request, env);
  } catch (e) {
    const error2 = reduceError(e);
    const body = JSON.stringify(error2);
    const headers = {
      "Content-Type": "application/json",
      "MF-Experimental-Error-Stack": "true"
    };
    const encoded = encodeURIComponent(body);
    if (encoded.length <= 8192) {
      headers["MF-Experimental-Error-Stack-Payload"] = encoded;
    }
    return new Response(body, { status: 500, headers });
  }
}, "jsonError");
var middleware_miniflare3_json_error_default = jsonError;

// .wrangler/tmp/bundle-XrngFY/middleware-insertion-facade.js
var __INTERNAL_WRANGLER_MIDDLEWARE__ = [
  middleware_ensure_req_body_drained_default,
  middleware_miniflare3_json_error_default
];
var middleware_insertion_facade_default = src_default;

// ../../../../.nvm/versions/node/v24.22.3/lib/node_modules/wrangler/templates/middleware/common.ts
var __facade_middleware__ = [];
function __facade_register__(...args) {
  __facade_middleware__.push(...args.flat());
}
__name(__facade_register__, "__facade_register__");
function __facade_invokeChain__(request, env, ctx, dispatch, middlewareChain) {
  const [head, ...tail] = middlewareChain;
  const middlewareCtx = {
    dispatch,
    next(newRequest, newEnv) {
      return __facade_invokeChain__(newRequest, newEnv, ctx, dispatch, tail);
    }
  };
  return head(request, env, ctx, middlewareCtx);
}
__name(__facade_invokeChain__, "__facade_invokeChain__");
function __facade_invoke__(request, env, ctx, dispatch, finalMiddleware) {
  return __facade_invokeChain__(request, env, ctx, dispatch, [
    ...__facade_middleware__,
    finalMiddleware
  ]);
}
__name(__facade_invoke__, "__facade_invoke__");

// .wrangler/tmp/bundle-XrngFY/middleware-loader.entry.ts
var __Facade_ScheduledController__ = class ___Facade_ScheduledController__ {
  constructor(scheduledTime, cron, noRetry) {
    this.scheduledTime = scheduledTime;
    this.cron = cron;
    this.#noRetry = noRetry;
  }
  scheduledTime;
  cron;
  static {
    __name(this, "__Facade_ScheduledController__");
  }
  #noRetry;
  noRetry() {
    if (!(this instanceof ___Facade_ScheduledController__)) {
      throw new TypeError("Illegal invocation");
    }
    this.#noRetry();
  }
};
function wrapExportedHandler(worker) {
  if (__INTERNAL_WRANGLER_MIDDLEWARE__ === void 0 || __INTERNAL_WRANGLER_MIDDLEWARE__.length === 0) {
    return worker;
  }
  for (const middleware of __INTERNAL_WRANGLER_MIDDLEWARE__) {
    __facade_register__(middleware);
  }
  const fetchDispatcher = /* @__PURE__ */ __name(function(request, env, ctx) {
    if (worker.fetch === void 0) {
      throw new Error("Handler does not export a fetch() function.");
    }
    return worker.fetch(request, env, ctx);
  }, "fetchDispatcher");
  return {
    ...worker,
    fetch(request, env, ctx) {
      const dispatcher = /* @__PURE__ */ __name(function(type, init) {
        if (type === "scheduled" && worker.scheduled !== void 0) {
          const controller = new __Facade_ScheduledController__(
            Date.now(),
            init.cron ?? "",
            () => {
            }
          );
          return worker.scheduled(controller, env, ctx);
        }
      }, "dispatcher");
      return __facade_invoke__(request, env, ctx, dispatcher, fetchDispatcher);
    }
  };
}
__name(wrapExportedHandler, "wrapExportedHandler");
function wrapWorkerEntrypoint(klass) {
  if (__INTERNAL_WRANGLER_MIDDLEWARE__ === void 0 || __INTERNAL_WRANGLER_MIDDLEWARE__.length === 0) {
    return klass;
  }
  for (const middleware of __INTERNAL_WRANGLER_MIDDLEWARE__) {
    __facade_register__(middleware);
  }
  return class extends klass {
    #fetchDispatcher = /* @__PURE__ */ __name((request, env, ctx) => {
      this.env = env;
      this.ctx = ctx;
      if (super.fetch === void 0) {
        throw new Error("Entrypoint class does not define a fetch() function.");
      }
      return super.fetch(request);
    }, "#fetchDispatcher");
    #dispatcher = /* @__PURE__ */ __name((type, init) => {
      if (type === "scheduled" && super.scheduled !== void 0) {
        const controller = new __Facade_ScheduledController__(
          Date.now(),
          init.cron ?? "",
          () => {
          }
        );
        return super.scheduled(controller);
      }
    }, "#dispatcher");
    fetch(request) {
      return __facade_invoke__(
        request,
        this.env,
        this.ctx,
        this.#dispatcher,
        this.#fetchDispatcher
      );
    }
  };
}
__name(wrapWorkerEntrypoint, "wrapWorkerEntrypoint");
var WRAPPED_ENTRY;
if (typeof middleware_insertion_facade_default === "object") {
  WRAPPED_ENTRY = wrapExportedHandler(middleware_insertion_facade_default);
} else if (typeof middleware_insertion_facade_default === "function") {
  WRAPPED_ENTRY = wrapWorkerEntrypoint(middleware_insertion_facade_default);
}
var middleware_loader_entry_default = WRAPPED_ENTRY;
export {
  __INTERNAL_WRANGLER_MIDDLEWARE__,
  middleware_loader_entry_default as default
};
//# sourceMappingURL=index.js.map
