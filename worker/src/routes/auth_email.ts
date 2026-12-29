import type { Env } from '../env';
import type { Auth } from '../lib/auth';
import { accountByEmail, accountById, atDeviceLimit, deviceCount, findOrCreateByEmail, markEmailVerified, mergeIntoAccount, normalizeEmail } from '../lib/accounts';
import { nowSeconds, randomBase64Url, timingSafeEqual } from '../lib/crypto';
import { renderLoginEmail, normalizeLanguage } from '../lib/email_templates';
import { sendLoginEmail } from '../lib/email_router';
import { HttpError, clientIp, json, readJson } from '../lib/http';
import { hit } from '../lib/rate_limit';
import { applyReferralCode, isReferralCodeShape } from '../lib/referrals';
import { hashValue, newLinkToken, newLoginCode, normalizeCode } from '../lib/tokens';
import { cfg } from './config';

/** Limits for sign-in (blueprint 52.5), from config `auth` with the blueprint's numbers as defaults. */
export interface AuthLimits {
  codeTtlS: number;
  maxCodeAttempts: number;
  emailsPerAddressHour: number;
  emailsPerAddressDay: number;
  requestsPerIpHour: number;
  verifiesPerIp15m: number;
  maxDevices: number;
}

export async function authLimits(db: D1Database): Promise<AuthLimits> {
  const c = (await cfg<Record<string, unknown>>(db, 'auth')) ?? {};
  const n = (k: string, d: number): number => (typeof c[k] === 'number' && Number.isInteger(c[k]) && (c[k] as number) > 0 ? (c[k] as number) : d);
  return {
    codeTtlS: n('code_ttl_s', 900),
    maxCodeAttempts: n('max_code_attempts', 5),
    emailsPerAddressHour: n('emails_per_address_hour', 5),
    emailsPerAddressDay: n('emails_per_address_day', 20),
    requestsPerIpHour: n('requests_per_ip_hour', 20),
    verifiesPerIp15m: n('verifies_per_ip_15m', 10),
    maxDevices: n('max_devices', 10),
  };
}

/** What every sign-in answers: the account summary and the wallet it now reaches. */
export async function signInResponse(db: D1Database, accountId: string, method: 'email' | 'google', created: boolean): Promise<Record<string, unknown>> {
  const account = await accountById(db, accountId);
  if (!account) throw new HttpError(401, 'unauthorized');
  const w = await db.prepare('SELECT balance, owed, support_id FROM wallets WHERE id = ?').bind(account.wallet_id).first<{ balance: number; owed: number; support_id: string | null }>();
  return {
    signed_in: true,
    method,
    email: account.email,
    referral_code: account.referral_code,
    balance: w?.balance ?? 0,
    owed: w?.owed ?? 0,
    support_id: w?.support_id ?? null,
    devices: await deviceCount(db, account.wallet_id),
    created,
  };
}

/**
 * `POST /v1/auth/email/request` (blueprint 52.3): sends a login email (a code and a web link in one message).
 * It always answers "sent" for a valid address, whether or not the address has an account, and never looks the account
 * up, so it cannot be used to find out who has one. Limits (per address per hour and day, per network address per hour)
 * are counted every time. Only keyed hashes of the token and code are stored, with a 15-minute expiry; asking again
 * retires the earlier unused ones, so at most one code per address is live.
 */
export async function handleEmailRequest(req: Request, env: Env, _auth: Auth): Promise<Response> {
  const limits = await authLimits(env.DB);
  const body = await readJson<{ email?: unknown; language?: unknown; referral_code?: unknown }>(req, 2048);
  const email = normalizeEmail(body.email);
  if (!email) throw new HttpError(400, 'invalid_email');

  let referral: string | null = null;
  if (typeof body.referral_code === 'string' && body.referral_code.trim() !== '') {
    referral = normalizeCode(body.referral_code);
    if (!isReferralCodeShape(referral)) throw new HttpError(400, 'invalid_referral');
  }

  // Count all three, always, so the counts stay honest; refuse if any is over.
  const addr = await hashValue(email, env.PEPPER);
  const ip = await hit(env.DB, `authreq:ip:${clientIp(req)}`, limits.requestsPerIpHour, 3600);
  const hour = await hit(env.DB, `authreq:h:${addr}`, limits.emailsPerAddressHour, 3600);
  const day = await hit(env.DB, `authreq:d:${addr}`, limits.emailsPerAddressDay, 86400);
  if (!ip.allowed || !hour.allowed || !day.allowed) throw new HttpError(429, 'rate_limited');

  const token = newLinkToken();
  const code = newLoginCode();
  const id = randomBase64Url(12);
  const now = nowSeconds();
  await env.DB.batch([
    env.DB.prepare('UPDATE auth_tokens SET used = 1 WHERE email = ? AND used = 0').bind(email),
    env.DB
      .prepare('INSERT INTO auth_tokens(id, email, token_hash, code_hash, referral_code, expires_at) VALUES(?, ?, ?, ?, ?, ?)')
      .bind(id, email, await hashValue(token, env.PEPPER), await hashValue(`${email}:${code}`, env.PEPPER), referral, now + limits.codeTtlS),
  ]);

  const message = renderLoginEmail({ to: email, language: normalizeLanguage(body.language), code, link: `${env.APP_ORIGIN}/#/auth?token=${token}&email=${encodeURIComponent(email)}` });
  try {
    await sendLoginEmail(env, message);
  } catch (e) {
    // Nothing was delivered, so the code is useless: remove it.
    await env.DB.prepare('DELETE FROM auth_tokens WHERE id = ?').bind(id).run();
    throw e;
  }
  return json({ status: 'sent', expires_in: limits.codeTtlS });
}

interface TokenRow {
  id: string;
  email: string;
  code_hash: string;
  referral_code: string | null;
}

const invalid = (): HttpError => new HttpError(400, 'invalid_code');

/**
 * `POST /v1/auth/email/verify`: signs in with a link token (`{token}`) or with the address and the six digits
 * (`{email, code}`). A wrong, expired, used or unknown code all give the same `invalid_code`. A code gets five tries
 * in total, counted by an atomic update BEFORE the comparison, so a burst of guesses cannot get more than five checks.
 * A correct code works once. On success the account is found or created, the device's anonymous wallet is merged into
 * it, and a referral code typed at request time is applied to a new account.
 */
export async function handleEmailVerify(req: Request, env: Env, auth: Auth): Promise<Response> {
  const limits = await authLimits(env.DB);
  if (!(await hit(env.DB, `authver:ip:${clientIp(req)}`, limits.verifiesPerIp15m, 900)).allowed) throw new HttpError(429, 'rate_limited');

  const body = await readJson<{ email?: unknown; code?: unknown; token?: unknown }>(req, 2048);
  const now = nowSeconds();
  let row: TokenRow | null;

  if (typeof body.token === 'string') {
    if (body.token.length < 20 || body.token.length > 200) throw invalid();
    row = await env.DB
      .prepare('SELECT id, email, code_hash, referral_code FROM auth_tokens WHERE token_hash = ? AND used = 0 AND expires_at > ?')
      .bind(await hashValue(body.token, env.PEPPER), now)
      .first<TokenRow>();
    if (!row) throw invalid();
  } else {
    const email = normalizeEmail(body.email);
    const code = typeof body.code === 'string' ? body.code.trim() : '';
    if (!email || !/^\d{6}$/.test(code)) throw invalid();
    const supplied = await hashValue(`${email}:${code}`, env.PEPPER);
    row = await env.DB
      .prepare('SELECT id, email, code_hash, referral_code FROM auth_tokens WHERE email = ? AND used = 0 AND expires_at > ? ORDER BY created_at DESC, rowid DESC LIMIT 1')
      .bind(email, now)
      .first<TokenRow>();
    if (!row) {
      timingSafeEqual(supplied, supplied);
      throw invalid();
    }
    const attempt = await env.DB
      .prepare('UPDATE auth_tokens SET attempts = attempts + 1 WHERE id = ? AND used = 0 AND attempts < ? RETURNING attempts')
      .bind(row.id, limits.maxCodeAttempts)
      .first<{ attempts: number }>();
    if (!attempt) throw invalid();
    if (!timingSafeEqual(supplied, row.code_hash)) {
      if (attempt.attempts >= limits.maxCodeAttempts) await env.DB.prepare('UPDATE auth_tokens SET used = 1 WHERE id = ?').bind(row.id).run();
      throw invalid();
    }
  }

  // The code is right. Refuse a device over the limit BEFORE using it up, so the person can free a slot and retry.
  const existing = await accountByEmail(env.DB, row.email);
  if (existing && (await atDeviceLimit(env.DB, auth.deviceId, existing, limits.maxDevices))) throw new HttpError(409, 'device_limit');

  const used = await env.DB.prepare('UPDATE auth_tokens SET used = 1 WHERE id = ? AND used = 0 AND expires_at > ?').bind(row.id, now).run();
  if ((used.meta.changes ?? 0) !== 1) throw invalid();

  const { account, created } = await findOrCreateByEmail(env.DB, row.email, now);
  await markEmailVerified(env.DB, account.id, now);
  // The referral is applied BEFORE the device is re-pointed, so the self-referral check still sees the wallet the device was on.
  if (created && row.referral_code) {
    await applyReferralCode(env.DB, { accountId: account.id, walletId: account.wallet_id, deviceId: auth.deviceId, code: row.referral_code });
  }
  const merged = await mergeIntoAccount(env.DB, auth.deviceId, account, limits.maxDevices);
  if (merged === 'device_limit') throw new HttpError(409, 'device_limit');
  if (merged === 'unknown_device') throw new HttpError(401, 'unauthorized');
  return json(await signInResponse(env.DB, account.id, 'email', created));
}
