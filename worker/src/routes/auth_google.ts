import type { Env } from '../env';
import type { Auth } from '../lib/auth';
import { findOrCreateByGoogle, mergeIntoAccount, normalizeEmail } from '../lib/accounts';
import { HttpError, clientIp, json, readJson } from '../lib/http';
import { hit } from '../lib/rate_limit';
import { applyReferralCode, isReferralCodeShape } from '../lib/referrals';
import { normalizeCode } from '../lib/tokens';
import { authLimits, signInResponse } from './auth_email';
import { cfg } from './config';

const CERTS_URL = 'https://www.googleapis.com/oauth2/v3/certs';
const CERTS_TTL_MS = 3_600_000;
const ISSUERS = new Set(['https://accounts.google.com', 'accounts.google.com']);
/** Clock difference tolerated between Google's clock and ours. */
const SKEW_S = 60;

interface Jwk {
  kid: string;
  kty: string;
  n: string;
  e: string;
  alg?: string;
}

let certCache: { at: number; keys: Jwk[] } | null = null;

/** Clears the cached Google keys. Used by tests. */
export function clearGoogleCertCache(): void {
  certCache = null;
}

async function loadCerts(force: boolean): Promise<Jwk[]> {
  if (!force && certCache && Date.now() - certCache.at < CERTS_TTL_MS) return certCache.keys;
  const res = await fetch(CERTS_URL, { signal: AbortSignal.timeout(10_000) });
  if (!res.ok) throw new HttpError(503, 'google_unavailable');
  const j = (await res.json().catch(() => null)) as { keys?: unknown } | null;
  const keys = (Array.isArray(j?.keys) ? j.keys : []).filter((k): k is Jwk => !!k && typeof (k as Jwk).kid === 'string' && typeof (k as Jwk).n === 'string' && typeof (k as Jwk).e === 'string' && (k as Jwk).kty === 'RSA');
  if (keys.length === 0) throw new HttpError(503, 'google_unavailable');
  certCache = { at: Date.now(), keys };
  return keys;
}

const b64urlToBytes = (s: string): Uint8Array<ArrayBuffer> => {
  const b = atob(s.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(s.length / 4) * 4, '='));
  const out = new Uint8Array(new ArrayBuffer(b.length));
  for (let i = 0; i < b.length; i++) out[i] = b.charCodeAt(i);
  return out;
};

const decodeJson = (s: string): Record<string, unknown> | null => {
  try {
    const v = JSON.parse(new TextDecoder().decode(b64urlToBytes(s)));
    return v && typeof v === 'object' && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
  } catch {
    return null;
  }
};

export interface GoogleClaims {
  sub: string;
  email: string;
  /** Google is authoritative for the address: a Gmail address, or a Workspace account (`hd` claim). */
  authoritative: boolean;
}

const GMAIL = new Set(['gmail.com', 'googlemail.com']);

/**
 * Verifies a Google ID token (blueprint 52.4): the RS256 signature against Google's published keys (matched by `kid`,
 * cached for an hour, re-fetched once if the `kid` is unknown), the issuer, the audience (one of the configured client
 * ids), the expiry, and that the email is present and verified. Returns null for anything wrong, with no detail, so a
 * caller cannot learn which check failed. A Google outage throws 503.
 */
export async function verifyGoogleIdToken(token: string, clientIds: string[], nowS: number = Math.floor(Date.now() / 1000)): Promise<GoogleClaims | null> {
  if (clientIds.length === 0 || token.length > 4096) return null;
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  const [h, p, s] = parts as [string, string, string];
  const header = decodeJson(h);
  const payload = decodeJson(p);
  if (!header || !payload || header.alg !== 'RS256' || typeof header.kid !== 'string') return null;

  let keys = await loadCerts(false);
  let jwk = keys.find((k) => k.kid === header.kid);
  if (!jwk) {
    keys = await loadCerts(true);
    jwk = keys.find((k) => k.kid === header.kid);
  }
  if (!jwk) return null;

  let ok = false;
  try {
    const key = await crypto.subtle.importKey('jwk', { kty: 'RSA', n: jwk.n, e: jwk.e, alg: 'RS256', ext: true }, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
    ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64urlToBytes(s), new TextEncoder().encode(`${h}.${p}`));
  } catch {
    return null;
  }
  if (!ok) return null;

  const aud = payload.aud;
  if (typeof payload.iss !== 'string' || !ISSUERS.has(payload.iss)) return null;
  if (typeof aud !== 'string' || !clientIds.includes(aud)) return null;
  if (typeof payload.exp !== 'number' || payload.exp + SKEW_S < nowS) return null;
  if (typeof payload.iat === 'number' && payload.iat - SKEW_S > nowS) return null;
  if (typeof payload.sub !== 'string' || payload.sub.length === 0 || payload.sub.length > 255) return null;
  // Google sends the flag as a boolean, or sometimes as the text "true".
  if (payload.email_verified !== true && payload.email_verified !== 'true') return null;
  const email = normalizeEmail(payload.email);
  if (!email) return null;
  const authoritative = GMAIL.has(email.slice(email.indexOf('@') + 1)) || (typeof payload.hd === 'string' && payload.hd.length > 0);
  return { sub: payload.sub, email, authoritative };
}

/** The configured Google OAuth client ids (web and Android), a comma-separated secret. */
export function googleClientIds(env: Env): string[] {
  return (env.GOOGLE_OAUTH_CLIENT_IDS ?? '').split(',').map((s) => s.trim()).filter(Boolean);
}

/**
 * `POST /v1/auth/google`: sign in with a Google ID token. Finds the account by Google id or by verified email (so Google
 * and email sign-in reach one wallet), creates it if new, merges this device's anonymous wallet, and returns the account
 * summary. Costs nothing and sends no email. Off until the `google_signin_enabled` flag is on (gate G16).
 */
export async function handleGoogleSignIn(req: Request, env: Env, auth: Auth): Promise<Response> {
  const flags = (await cfg<Record<string, unknown>>(env.DB, 'flags')) ?? {};
  if (flags.google_signin_enabled !== true) throw new HttpError(403, 'signin_disabled');
  const limits = await authLimits(env.DB);
  if (!(await hit(env.DB, `authver:ip:${clientIp(req)}`, limits.verifiesPerIp15m, 900)).allowed) throw new HttpError(429, 'rate_limited');

  const body = await readJson<{ id_token?: unknown; referral_code?: unknown }>(req, 8192);
  if (typeof body.id_token !== 'string' || body.id_token.length === 0) throw new HttpError(400, 'invalid_token');
  const claims = await verifyGoogleIdToken(body.id_token, googleClientIds(env));
  if (!claims) throw new HttpError(401, 'invalid_token');

  const found = await findOrCreateByGoogle(env.DB, claims);
  if (found === 'conflict') throw new HttpError(409, 'account_conflict');
  const { account, created } = found;

  // Before the device is re-pointed, so the self-referral check still sees the wallet the device was on.
  if (created && typeof body.referral_code === 'string') {
    const code = normalizeCode(body.referral_code);
    if (isReferralCodeShape(code)) await applyReferralCode(env.DB, { accountId: account.id, walletId: account.wallet_id, deviceId: auth.deviceId, code });
  }
  const merged = await mergeIntoAccount(env.DB, auth.deviceId, account, limits.maxDevices);
  if (merged === 'device_limit') throw new HttpError(409, 'device_limit');
  if (merged === 'unknown_device') throw new HttpError(401, 'unauthorized');
  return json(await signInResponse(env.DB, account.id, 'google', created));
}
