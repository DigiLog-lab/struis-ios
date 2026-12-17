// TestFlight only. Enrollment is deliberately not exposed to the network.
// All device keys and subscription deadlines must come from verified Apple proofs.
import { decode } from "cborg";
import { p256 } from "@noble/curves/nist.js";

type Env = {
  DB?: D1Database;
  SIGNING_KEY?: string; // PKCS#8, base64
  ISSUER?: string;
  PROVIDER_ID?: string;
  ACCOUNT_ID?: string;
};

const appID = "4D4W8FMKMW.com.digiloglab.strius";
const audience = "https://api.openai.com/v1";
const subject = "struis-testflight-probe";
const text = new TextEncoder();
const sha = async (bytes: Uint8Array) => new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
const b64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
const bytes = (value: string) => Uint8Array.from(atob(value), c => c.charCodeAt(0));
const part = (object: object) => b64(text.encode(JSON.stringify(object)));
const rsa = { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" };

function reply(status: number, body: object) {
  return Response.json(body, { status, headers: {
    "cache-control": "no-store", "x-content-type-options": "nosniff", "referrer-policy": "no-referrer",
  } });
}
const unavailable = () => reply(503, { error: "not_ready" });
const denied = () => reply(403, { error: "denied" });

async function signingKey(value: string) {
  const key = await crypto.subtle.importKey("pkcs8", bytes(value), rsa, true, ["sign"]);
  const exported = await crypto.subtle.exportKey("jwk", key);
  if (exported instanceof ArrayBuffer) throw new Error("Invalid export");
  const { n, e } = exported;
  if (!n || !e || n.length < 342) throw new Error("Invalid key");
  // Public allowlist only. Never serialize the exported private JWK.
  const kid = b64(await sha(text.encode(JSON.stringify({ e, kty: "RSA", n }))));
  return { key, jwk: { n, e, kid, kty: "RSA", alg: "RS256", use: "sig" } };
}

async function verify(assertion: string, challenge: string, spki: string) {
  const proof = decode(bytes(assertion), { strict: true, allowIndefinite: false, rejectDuplicateMapKeys: true });
  const auth = proof.authenticatorData;
  if (!(auth instanceof Uint8Array) || auth.length !== 37 || !(proof.signature instanceof Uint8Array)) return 0;
  const rp = await sha(text.encode(appID));
  if (!rp.every((v, i) => auth[i] === v)) return 0;
  const count = new DataView(auth.buffer, auth.byteOffset, auth.byteLength).getUint32(33);
  const hash = await sha(text.encode("struis-wif-testflight-v1\n" + challenge));
  const nonce = await sha(new Uint8Array([...auth, ...hash]));
  const key = await crypto.subtle.importKey("spki", bytes(spki), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  const sig = p256.Signature.fromBytes(proof.signature, "der").toBytes("compact");
  return await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, sig, nonce) ? count : 0;
}

const active = `stopped=0 AND EXISTS (
  SELECT 1 FROM subscriptions WHERE ref=devices.subscription AND stopped=0 AND valid_until>unixepoch()
)`;

async function handle(request: Request, env: Env) {
  const url = new URL(request.url);
  const path = url.pathname;
  if (url.search) return reply(400, { error: "invalid_request" });
  if (path === "/health" && request.method === "GET") {
    return reply(200, { service: "struis-openai-auth", status: "ok", enrollment: false });
  }
  if (path === "/.well-known/jwks.json" && request.method === "GET") {
    if (!env.SIGNING_KEY) return unavailable();
    return reply(200, { keys: [(await signingKey(env.SIGNING_KEY)).jwk] });
  }
  if (path !== "/v1/challenge" && path !== "/v1/token") return reply(404, { error: "not_found" });
  if (request.method !== "POST") return reply(405, { error: "method_not_allowed" });
  if (!env.DB || !env.SIGNING_KEY || !env.PROVIDER_ID || !env.ACCOUNT_ID ||
      env.ISSUER !== url.origin || url.protocol !== "https:") return unavailable();
  if (request.headers.get("content-type")?.split(";")[0].trim() !== "application/json") {
    return reply(415, { error: "json_required" });
  }
  const reader = request.body?.getReader();
  const tooLarge = () => reply(413, { error: "invalid_length" });
  if (!reader || request.headers.has("content-encoding")) return tooLarge();
  const buffer = new Uint8Array(2048);
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (size + value.length > buffer.length) {
      await reader.cancel();
      return tooLarge();
    }
    buffer.set(value, size);
    size += value.length;
  }
  let body: Record<string, unknown>;
  try { body = JSON.parse(new TextDecoder().decode(buffer.subarray(0, size))); } catch { return denied(); }
  if (!body || typeof body !== "object" || typeof body.device !== "string" ||
      !/^[a-zA-Z0-9_-]{43}$/.test(body.device)) return denied();
  const db = env.DB;
  if (path === "/v1/challenge") {
    if (Object.keys(body).length !== 1) return denied();
    const value = b64(crypto.getRandomValues(new Uint8Array(32)));
    const row = await db.prepare(`UPDATE devices SET challenge=?,deadline=unixepoch()+60
      WHERE id=? AND ${active} AND (challenge IS NULL OR deadline<=unixepoch())
      RETURNING challenge,deadline`).bind(value, body.device).first();
    if (row) return reply(200, row);
    const pending = await db.prepare(`SELECT challenge,deadline FROM devices
      WHERE id=? AND ${active} AND challenge IS NOT NULL AND deadline>unixepoch()`).bind(body.device).first();
    return pending ? reply(200, pending) : denied();
  }
  if (Object.keys(body).length !== 3 || typeof body.challenge !== "string" ||
      typeof body.assertion !== "string" || !/^[a-zA-Z0-9_-]{43}$/.test(body.challenge)) return denied();
  const row = await db.prepare(`SELECT spki,subscription FROM devices
    WHERE id=? AND challenge=? AND deadline>unixepoch() AND ${active}`)
    .bind(body.device, body.challenge).first<{ spki: string; subscription: string }>();
  if (!row) return denied();
  let count: number;
  try { count = await verify(body.assertion, body.challenge, row.spki); } catch { return denied(); }
  if (!count) return denied();
  const { key, jwk } = await signingKey(env.SIGNING_KEY);
  // Consume and re-check the key, counter and latest subscription in one D1 write.
  const accepted = await db.prepare(`UPDATE devices SET sign_count=?,challenge=NULL,deadline=0
    WHERE id=? AND spki=? AND subscription=? AND sign_count<? AND challenge=? AND deadline>unixepoch() AND ${active}
    RETURNING (SELECT valid_until FROM subscriptions WHERE ref=?) AS expiry`)
    .bind(count, body.device, row.spki, row.subscription, count, body.challenge, row.subscription).first<{ expiry: number }>();
  if (!accepted) return denied();
  const iat = Math.floor(Date.now() / 1000);
  const exp = Math.min(iat + 300, accepted.expiry);
  if (!(exp > iat)) return denied();
  const header = part({ alg: "RS256", kid: jwk.kid, typ: "JWT" });
  const claims = part({ iss: env.ISSUER, aud: audience, sub: subject, iat, exp, jti: crypto.randomUUID() });
  const input = header + "." + claims;
  const signature = await crypto.subtle.sign(rsa, key, text.encode(input));
  return reply(200, { jwt: input + "." + b64(new Uint8Array(signature)), provider: env.PROVIDER_ID, account: env.ACCOUNT_ID });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try { return await handle(request, env); } catch { return unavailable(); }
  },
};
