import assert from "node:assert/strict";
import test from "node:test";

import worker from "../src/index.js";

class MemoryKV {
  values = new Map();

  async put(key, value) {
    this.values.set(key, value);
  }

  async get(key) {
    return this.values.get(key) ?? null;
  }

  async delete(key) {
    this.values.delete(key);
  }
}

function environment() {
  return { UPLOAD_TOKEN: "test-token", CONFIGS: new MemoryKV() };
}

function request(path, options = {}) {
  return new Request(`https://config.example${path}`, options);
}

test("uploads, serves and deletes a temporary config", async () => {
  const env = environment();
  const upload = await worker.fetch(
    request("/v1/configs", {
      method: "POST",
      headers: {
        authorization: "Bearer test-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({ name: "Test", yaml: "proxies: []\n" }),
    }),
    env,
  );
  assert.equal(upload.status, 201);
  const created = await upload.json();
  assert.match(created.url, /^https:\/\/config\.example\/c\//);

  const fetched = await worker.fetch(request(`/c/${created.id}`), env);
  assert.equal(fetched.status, 200);
  assert.equal(await fetched.text(), "proxies: []\n");

  const removed = await worker.fetch(
    request(`/v1/configs/${created.id}`, {
      method: "DELETE",
      headers: { authorization: "Bearer test-token" },
    }),
    env,
  );
  assert.equal(removed.status, 204);
  assert.equal((await worker.fetch(request(`/c/${created.id}`), env)).status, 404);
});

test("rejects uploads without the token", async () => {
  const response = await worker.fetch(
    request("/v1/configs", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name: "Test", yaml: "proxies: []" }),
    }),
    environment(),
  );
  assert.equal(response.status, 401);
});
