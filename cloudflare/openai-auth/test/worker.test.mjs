import { test } from "node:test";
import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, createPublicKey, sign, verify } from "node:crypto";
import { readFile } from "node:fs/promises";
import { encode } from "cborg";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";

const origin = "https://wif-test.digiloglab.com";
function start(t, options = {}) {
  const mf = new Miniflare(convertV4MiniflareOptions({ modules: true, scriptPath: "dist/index.js",
    compatibilityDate: "2026-09-25", ...options }));
  t.after(() => mf.dispose());
  const request = (path, data) => mf.dispatchFetch(origin + path, data && {
    method: "POST", headers: {"content-type": "application/json"}, body: JSON.stringify(data)
  });
  return { mf, request };
}

test("bootstrap only serves health", async t => {
  const { request } = start(t);
  assert.deepEqual(await (await request("/health")).json(),
    { service: "struis-openai-auth", status: "ok", enrollment: false });
  assert.equal((await request("/.well-known/jwks.json")).status, 503);
  for (const endpoint of ["challenge", "token"]) {
    assert.equal((await request("/v1/" + endpoint, {})).status, 503);
  }
  assert.equal((await request("/v1/enroll", {})).status, 404);
});

const hash = data => createHash("sha256").update(data).digest();
function assertion(key, challenge, count, app = "4D4W8FMKMW.com.digiloglab.strius") {
  const auth = Buffer.alloc(37);
  hash(app).copy(auth);
  auth.writeUInt32BE(count, 33);
  const nonce = hash(Buffer.concat([auth, hash("struis-wif-testflight-v1\n" + challenge)]));
  return Buffer.from(encode({ authenticatorData: new Uint8Array(auth),
    signature: new Uint8Array(sign("sha256", nonce, key)) })).toString("base64");
}

test("verified device, atomic challenge consumption and subscription isolation", async t => {
  const signer = generateKeyPairSync("rsa", { modulusLength: 2048 });
  const { mf, request } = start(t, { d1Databases: ["DB"], bindings: {
    ISSUER: origin, PROVIDER_ID: "provider", ACCOUNT_ID: "account",
    SIGNING_KEY: signer.privateKey.export({ type: "pkcs8", format: "der" }).toString("base64")
  } });
  const db = await mf.getD1Database("DB");
  const sql = await readFile("migrations/0001_verified.sql", "utf8");
  for (const stmt of sql.split(";")) if (stmt.trim()) await db.prepare(stmt).run();
  const expiry = Math.floor(Date.now()/1000) + 120;
  const devices = [];
  for (const ref of ["A","A","B"]) {
    const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
    const spki = publicKey.export({type:"spki", format:"der"});
    const id = hash(spki).toString("base64url");
    await db.prepare("INSERT OR IGNORE INTO subscriptions(ref, valid_until) VALUES(?,?)").bind(ref, expiry).run();
    await db.prepare("INSERT INTO devices(id, subscription, spki) VALUES(?,?,?)")
      .bind(id, ref, spki.toString("base64")).run();
    devices.push({id, privateKey});
  }
  const [a, second, b] = devices;
  const get = device => request("/v1/challenge", {device:device.id});
  async function challenge(device) {
    const response = await get(device);
    assert.equal(response.status, 200);
    return (await response.json()).challenge;
  }
  const submit = (device, value, count, key = device.privateKey, app) =>
    request("/v1/token", {device:device.id, challenge:value, assertion:assertion(key,value,count,app)});
  assert.equal((await request("/v1/challenge", {device:a.id, input:"extra"})).status, 403);
  assert.equal((await request("/v1/challenge", {device:"a".repeat(2049)})).status, 413);
  const c = await challenge(a);
  assert.equal(await challenge(a), c);
  assert.equal((await submit(a,c,1,b.privateKey)).status, 403);
  assert.equal((await submit(a,c,1,a.privateKey,"wrong")).status, 403);
  const results = await Promise.all([submit(a,c,1),submit(a,c,1)]);
  assert.deepEqual(results.map(r => r.status).sort(), [200,403]);
  const ok = results.find(r => r.status === 200);
  assert.equal(ok.headers.get("cache-control"), "no-store");
  const { jwt, provider, account } = await ok.json();
  assert.equal(provider, "provider");
  assert.equal(account, "account");
  const [header,payload,sig] = jwt.split(".");
  const parse = part => JSON.parse(Buffer.from(part, "base64url"));
  const [jwk] = (await (await request("/.well-known/jwks.json")).json()).keys;
  assert.deepEqual(Object.keys(jwk).sort(), ["alg","e","kid","kty","n","use"]);
  assert.equal(parse(header).kid, jwk.kid);
  assert.ok(verify("sha256", Buffer.from(header+"."+payload),
    createPublicKey({key:jwk,format:"jwk"}), Buffer.from(sig,"base64url")));
  const claims = parse(payload);
  assert.equal(claims.exp, expiry);
  assert.equal(claims.iss, origin);
  assert.equal(claims.sub, "struis-testflight-probe");
  assert.equal(claims.aud, "https://api.openai.com/v1");
  const next = await challenge(a);
  assert.equal((await submit(a,next,1)).status, 403);
  await db.prepare("UPDATE devices SET deadline=0 WHERE id=?").bind(a.id).run();
  assert.equal((await submit(a,next,2)).status, 403);
  const pending = await challenge(a);
  await db.prepare("UPDATE subscriptions SET stopped=1 WHERE ref='A'").run();
  assert.equal((await submit(a,pending,2)).status, 403);
  assert.equal((await get(second)).status, 403);
  assert.equal((await submit(b,await challenge(b),1)).status, 200);
  await db.prepare("UPDATE devices SET stopped=1 WHERE id=?").bind(b.id).run();
  assert.equal((await get(b)).status, 403);
  await db.prepare("UPDATE subscriptions SET stopped=0,valid_until=0").run();
  assert.equal((await get(a)).status, 403);
});
