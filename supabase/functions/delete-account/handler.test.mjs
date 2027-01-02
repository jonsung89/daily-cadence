// node --test, on the compiled files. See supabase/README.md.
import assert from "node:assert/strict";
import { generateKeyPairSync, createPublicKey, verify } from "node:crypto";
import { test } from "node:test";

const { deleteAccount } = await import(new URL("handler.js", `file://${process.env.BUILT}/`));

const ME = "me-id";
const pair = generateKeyPairSync("ec", { namedCurve: "P-256" });
const appleKey = {
  teamId: "TEAM", keyId: "KEY", clientId: "com.example.app",
  privateKey: pair.privateKey.export({ type: "pkcs8", format: "pem" }),
};
const token = (sub) => `x.${Buffer.from(JSON.stringify({ sub })).toString("base64url")}.x`;

/// A small Storage, accounts and notes. `log` keeps the order of things.
function world({ files = {}, identities = [], fail = {} } = {}) {
  const w = { files: { "note-media": [], "note-backgrounds": [], "profile-images": [], ...files }, log: [], calls: [] };
  const storage = {
    from: (bucket) => ({
      async list(folder, { limit, offset = 0 }) {
        if (fail.list === bucket) return { data: null, error: { message: "down" } };
        const names = new Map();
        for (const path of w.files[bucket]) {
          if (!path.startsWith(folder + "/")) continue;
          const [name, ...rest] = path.slice(folder.length + 1).split("/");
          names.set(name, rest.length ? null : "id");
        }
        const data = [...names].sort(([a], [b]) => a < b ? -1 : 1).slice(offset, offset + Math.min(limit, 1000));
        return { data: data.map(([name, id]) => ({ name, id })), error: null };
      },
      async remove(paths) {
        if (fail.remove === bucket) return { data: null, error: { message: "refused" } };
        if (fail.removeQuietly === bucket) return { data: [], error: null };
        w.files[bucket] = w.files[bucket].filter((path) => !paths.includes(path));
        return { data: paths.map((name) => ({ name })), error: null };
      },
    }),
  };
  const setup = {
    appleKey,
    userClient: () => ({
      auth: { getUser: async () => fail.session ? { error: { message: "no" } } : { data: { user: { id: ME, identities } } } },
      from: () => ({ delete: () => ({ eq: async (_, id) => { w.log.push(`notes ${id}`); return { error: null }; } }) }),
    }),
    adminClient: () => ({
      storage,
      auth: { admin: { deleteUser: async (id) => { w.log.push(`account ${id}`); w.onDelete?.(); return { error: null }; } } },
    }),
    fetch: async (url, { body }) => {
      const path = url.replace("https://appleid.apple.com", "");
      w.calls.push({ path, form: Object.fromEntries(new URLSearchParams(body)) });
      w.log.push(path);
      if (fail.apple === path) return new Response('{"error":"invalid_grant"}', { status: 400 });
      return path === "/auth/token"
        ? Response.json({ refresh_token: "refresh", id_token: token(fail.otherPerson ? "someone" : "apple-me") })
        : new Response(null, { status: 200 });
    },
  };
  w.run = (body, headers = { Authorization: "Bearer t" }) =>
    deleteAccount(new Request("https://x/", { method: "POST", headers, body: body && JSON.stringify(body) }), setup);
  w.setup = setup;
  return w;
}
const apple = [{ provider: "apple", identity_data: { sub: "apple-me" } }];
const mine = (n, prefix = "") => Array.from({ length: n }, (_, i) => `${ME}/${prefix}${String(i).padStart(5, "0")}.jpg`);

test("deletes every file, past one page and in folders, and nobody else's", async () => {
  const w = world({ files: { "note-media": [...mine(2300), ...mine(1200, "0sub/"), ...mine(3, "a/b/"), "other/1.jpg"], "profile-images": mine(1) } });
  const answer = await w.run();
  assert.equal(answer.status, 200);
  assert.deepEqual((await answer.json()).removed, { "note-media": 3503, "note-backgrounds": 0, "profile-images": 1 });
  assert.deepEqual(w.files["note-media"], ["other/1.jpg"]);
  assert.deepEqual(w.log, [`notes ${ME}`, `account ${ME}`]);
});

for (const how of ["list", "remove", "removeQuietly"]) {
  test(`keeps the account when files stay behind (${how})`, async () => {
    const w = world({ files: { "note-backgrounds": mine(2) }, fail: { [how]: "note-backgrounds" } });
    assert.equal((await w.run()).status, 500);
    assert.ok(!w.log.includes(`account ${ME}`));
  });
}

test("catches an upload that landed while the account was being deleted", async () => {
  const w = world();
  w.onDelete = () => w.files["note-media"].push(`${ME}/late.jpg`);
  assert.equal((await w.run()).status, 200);
  assert.deepEqual(w.files["note-media"], []);
});

test("disconnects Apple first, with a secret Apple would accept", async () => {
  const w = world({ identities: apple });
  assert.equal((await w.run({ apple_code: "code" })).status, 200);
  assert.deepEqual(w.log, ["/auth/token", "/auth/revoke", `notes ${ME}`, `account ${ME}`]);
  const [exchange, revoke] = w.calls.map((call) => call.form);
  assert.equal(exchange.code, "code");
  assert.equal(exchange.grant_type, "authorization_code");
  assert.equal(revoke.token, "refresh");
  assert.equal(revoke.token_type_hint, "refresh_token");

  const [header, payload, signature] = exchange.client_secret.split(".");
  const read = (part) => JSON.parse(Buffer.from(part, "base64url"));
  assert.deepEqual(read(header), { alg: "ES256", kid: "KEY" });
  const { iat, exp, ...claims } = read(payload);
  assert.deepEqual(claims, { iss: "TEAM", aud: "https://appleid.apple.com", sub: "com.example.app" });
  assert.ok(exp > iat && exp - iat < 15777000);
  assert.ok(verify("sha256", Buffer.from(`${header}.${payload}`),
    { key: createPublicKey(pair.publicKey.export({ type: "spki", format: "pem" })), dsaEncoding: "ieee-p1363" },
    Buffer.from(signature, "base64url")));
});

const appleFailures = {
  "the code is refused": { fail: { apple: "/auth/token" } },
  "the revoke is refused": { fail: { apple: "/auth/revoke" } },
  "it is another person's Apple Account": { fail: { otherPerson: true } },
  "the account has no Apple sign-in": { identities: [{ provider: "google" }] },
};
for (const [name, options] of Object.entries(appleFailures)) {
  test(`deletes nothing when ${name}`, async () => {
    const w = world({ identities: apple, files: { "note-media": mine(1) }, ...options });
    const answer = await w.run({ apple_code: "code" });
    assert.equal(answer.status, 502);
    assert.equal((await answer.json()).code, "apple_not_disconnected");
    assert.equal(w.files["note-media"].length, 1);
    assert.ok(!w.log.some((line) => line.startsWith("notes") || line.startsWith("account")));
    if (options.fail?.otherPerson) assert.ok(!w.log.includes("/auth/revoke"));
  });
}

test("deletes nothing when the key isn't set", async () => {
  const w = world({ identities: apple });
  w.setup.appleKey = undefined;
  assert.equal((await w.run({ apple_code: "code" })).status, 502);
  assert.deepEqual(w.log, []);
});

test("still deletes an Apple account without a code", async () => {
  const w = world({ identities: apple });
  assert.equal((await w.run()).status, 200);
  assert.deepEqual(w.log, [`notes ${ME}`, `account ${ME}`]);
});

test("turns away a call without a session", async () => {
  const w = world({ fail: { session: true } });
  assert.equal((await w.run()).status, 401);
  assert.equal((await w.run(undefined, {})).status, 401);
  assert.deepEqual(w.log, []);
});
