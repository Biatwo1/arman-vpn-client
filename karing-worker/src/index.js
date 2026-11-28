const MAX_CONFIG_BYTES = 1024 * 1024;
const CONFIG_TTL_SECONDS = 600;

function json(value, status = 200) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

function authorized(request, env) {
  const expected = env.UPLOAD_TOKEN;
  if (!expected) return false;
  const value = request.headers.get("authorization") ?? "";
  return value === `Bearer ${expected}`;
}

function configUrl(request, id) {
  return `${new URL(request.url).origin}/c/${id}`;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204 });
    }

    if (url.pathname === "/v1/configs" && request.method === "POST") {
      if (!authorized(request, env)) return json({ error: "Unauthorized" }, 401);
      const contentLength = Number(request.headers.get("content-length") ?? "0");
      if (contentLength > MAX_CONFIG_BYTES) return json({ error: "Config is too large" }, 413);
      let body;
      try {
        body = await request.json();
      } catch {
        return json({ error: "Invalid JSON" }, 400);
      }
      const name = typeof body?.name === "string" ? body.name.trim().slice(0, 80) : "";
      const yaml = typeof body?.yaml === "string" ? body.yaml : "";
      if (!name || !yaml) return json({ error: "name and yaml are required" }, 400);
      if (new TextEncoder().encode(yaml).length > MAX_CONFIG_BYTES) {
        return json({ error: "Config is too large" }, 413);
      }
      const id = crypto.randomUUID();
      await env.CONFIGS.put(
        id,
        JSON.stringify({ name, yaml, createdAt: Date.now() }),
        { expirationTtl: CONFIG_TTL_SECONDS },
      );
      return json({ id, url: configUrl(request, id), expiresIn: CONFIG_TTL_SECONDS }, 201);
    }

    const configMatch = url.pathname.match(/^\/c\/([A-Za-z0-9-]+)$/);
    if (configMatch && request.method === "GET") {
      const value = await env.CONFIGS.get(configMatch[1]);
      if (!value) return json({ error: "Config expired or not found" }, 404);
      let stored;
      try {
        stored = JSON.parse(value);
      } catch {
        return json({ error: "Stored config is invalid" }, 500);
      }
      return new Response(stored.yaml, {
        headers: {
          "content-type": "text/yaml; charset=utf-8",
          "cache-control": "no-store",
          "x-content-type-options": "nosniff",
        },
      });
    }

    const deleteMatch = url.pathname.match(/^\/v1\/configs\/([A-Za-z0-9-]+)$/);
    if (deleteMatch && request.method === "DELETE") {
      if (!authorized(request, env)) return json({ error: "Unauthorized" }, 401);
      await env.CONFIGS.delete(deleteMatch[1]);
      return new Response(null, { status: 204 });
    }

    return json({ error: "Not found" }, 404);
  },
};
