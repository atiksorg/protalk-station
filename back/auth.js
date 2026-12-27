import crypto from "node:crypto";

const SESSION_TTL_MS = 1000 * 60 * 60 * 24 * 7; // 7 дней
const SIGNING_KEY = process.env.SESSION_SECRET
  ? crypto.createHash("sha256").update(process.env.SESSION_SECRET).digest()
  : crypto.randomBytes(32);

const revokedTokens = new Set();

function base64UrlEncode(bufferOrString) {
  return Buffer.from(bufferOrString)
    .toString("base64")
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

function base64UrlDecode(str) {
  const padded = str.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((str.length + 3) % 4);
  return Buffer.from(padded, "base64").toString("utf8");
}

function sign(data) {
  return base64UrlEncode(crypto.createHmac("sha256", SIGNING_KEY).update(data).digest());
}

export function createSessionToken(user) {
  const payload = {
    jti: crypto.randomBytes(12).toString("hex"),
    ruid: String(user.ruid),
    email: String(user.email || ""),
    partner_name: String(user.partner_name || "ProTalk"),
    partner_domain: String(user.partner_domain || "pro-talk.ru"),
    balance: Number(user.balance || 0),
    expiration: String(user.expiration || ""),
    user_bot_id: user.user_bot_id ? String(user.user_bot_id) : "",
    exp: Date.now() + SESSION_TTL_MS,
  };
  const body = base64UrlEncode(JSON.stringify(payload));
  const sig = sign(body);
  return `${body}.${sig}`;
}

export function verifySessionToken(token) {
  if (!token || typeof token !== "string") return null;
  const parts = token.split(".");
  if (parts.length !== 2) return null;
  const [body, sig] = parts;
  const expected = sign(body);
  const sigBuf = Buffer.from(sig);
  const expBuf = Buffer.from(expected);
  if (sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) {
    return null;
  }
  try {
    const payload = JSON.parse(base64UrlDecode(body));
    if (!payload?.ruid || typeof payload.exp !== "number" || payload.exp < Date.now()) {
      return null;
    }
    if (payload.jti && revokedTokens.has(payload.jti)) {
      return null;
    }
    return payload;
  } catch {
    return null;
  }
}

export function revokeSessionToken(token) {
  const payload = verifySessionToken(token);
  if (payload?.jti) {
    revokedTokens.add(payload.jti);
  }
}

export function extractBearerToken(req) {
  const header = req.headers.authorization || "";
  if (typeof header !== "string" || !header.startsWith("Bearer ")) {
    return null;
  }
  return header.slice(7).trim() || null;
}
