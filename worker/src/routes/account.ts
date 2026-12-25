import type { Env } from '../env';
import type { Auth } from '../lib/auth';
import { accountByWallet, deleteAccount, deleteAnonymousWallet, removeDevice, signOut } from '../lib/accounts';
import { requireCartoonMeAccount } from '../lib/cartoon_me';
import { HttpError, json, readJson } from '../lib/http';
import { hit } from '../lib/rate_limit';
import { referralSummary } from '../lib/referrals';

/** `GET /v1/me`: whether this device is signed in, and the wallet it reaches. */
export async function handleMe(env: Env, auth: Auth): Promise<Response> {
  const account = await accountByWallet(env.DB, auth.walletId);
  const w = await env.DB.prepare('SELECT balance, owed, ever_purchased, support_id FROM wallets WHERE id = ?').bind(auth.walletId).first<{ balance: number; owed: number; ever_purchased: number; support_id: string | null }>();
  if (!w) throw new HttpError(401, 'unauthorized');
  const devices = await env.DB.prepare('SELECT COUNT(*) AS n FROM devices WHERE wallet_id = ? AND revoked = 0').bind(auth.walletId).first<{ n: number }>();
  return json({
    signed_in: account !== null,
    method: account ? (account.google_sub ? 'google' : 'email') : null,
    email: account?.email ?? null,
    referral_code: account?.referral_code ?? null,
    balance: w.balance,
    owed: w.owed,
    ever_purchased: w.ever_purchased === 1,
    support_id: w.support_id,
    devices: devices?.n ?? 0,
    cartoon_me_attested: account?.adult_attested_at != null,
  });
}

/** `POST /v1/me/attest-adult`: "This is my own face and I am 18 or older". Stores only the time, on the account. */
export async function handleAttestAdult(req: Request, env: Env, auth: Auth): Promise<Response> {
  const account = await requireCartoonMeAccount(env, auth);
  const body = await readJson<{ confirm?: unknown }>(req, 256);
  if (body.confirm !== true) throw new HttpError(400, 'confirmation_required');
  await env.DB.prepare('UPDATE accounts SET adult_attested_at = COALESCE(adult_attested_at, ?) WHERE id = ?').bind(Math.floor(Date.now() / 1000), account.id).run();
  return json({ attested: true });
}

/** Most ledger rows an export lists, newest first. */
const EXPORT_LEDGER_ROWS = 5000;

/**
 * `GET /v1/me/export`: the person's own server data as JSON: the account, the wallet, the ledger and the purchase records.
 * Never a hash: purchase references and request keys are left out, and so is anything about other people.
 */
export async function handleExport(env: Env, auth: Auth): Promise<Response> {
  if (!(await hit(env.DB, `export:${auth.walletId}`, 10, 3600)).allowed) throw new HttpError(429, 'rate_limited');
  const account = await accountByWallet(env.DB, auth.walletId);
  const wallet = await env.DB.prepare('SELECT balance, owed, support_id, created_at FROM wallets WHERE id = ?').bind(auth.walletId).first();
  const ledger = await env.DB.prepare('SELECT delta, kind, created_at FROM ledger WHERE wallet_id = ? ORDER BY id DESC LIMIT ?').bind(auth.walletId, EXPORT_LEDGER_ROWS).all();
  const purchases = await env.DB.prepare('SELECT channel, product_id, credits, order_id, state, created_at, voided_at FROM purchases WHERE wallet_id = ? ORDER BY created_at DESC').bind(auth.walletId).all();
  const referral = account ? await referralSummary(env.DB, account) : null;
  return json(
    {
      exported_at: Math.floor(Date.now() / 1000),
      account: account ? { email: account.email, google_linked: account.google_sub !== null, created_at: account.created_at, referral_code: account.referral_code } : null,
      wallet,
      ledger: ledger.results,
      purchases: purchases.results,
      referral,
    },
    200,
    { 'Cache-Control': 'no-store' },
  );
}

/**
 * `DELETE /v1/me`: deletes the person's server data. For an account: the email and Google id are erased, the wallet is
 * retired (credits written off in the ledger), every device is revoked, and anonymized purchase records are kept
 * (they hold no personal data; the privacy page says so). For a device that never signed in: its wallet and device.
 */
export async function handleDeleteMe(env: Env, auth: Auth): Promise<Response> {
  const account = await accountByWallet(env.DB, auth.walletId);
  if (account) await deleteAccount(env.DB, account);
  else await deleteAnonymousWallet(env.DB, auth.walletId);
  return json({ deleted: true });
}

/** `POST /v1/auth/signout`: this device gets a fresh, empty, anonymous wallet; the account and its other devices are unaffected. */
export async function handleSignOut(env: Env, auth: Auth): Promise<Response> {
  const account = await accountByWallet(env.DB, auth.walletId);
  if (!account) throw new HttpError(409, 'not_signed_in');
  const fresh = await signOut(env.DB, auth.deviceId);
  return json({ signed_out: true, support_id: fresh.supportId, balance: 0 });
}

/** `GET /v1/me/devices`: the account's devices, so the Account screen can list and remove them. */
export async function handleDevices(env: Env, auth: Auth): Promise<Response> {
  if (!(await accountByWallet(env.DB, auth.walletId))) throw new HttpError(401, 'sign_in_required');
  const rows = await env.DB.prepare('SELECT id, platform, created_at, last_seen FROM devices WHERE wallet_id = ? AND revoked = 0 ORDER BY created_at').bind(auth.walletId).all<{ id: string; platform: string; created_at: number; last_seen: number }>();
  return json({ devices: rows.results.map((d) => ({ id: d.id, platform: d.platform, created_at: d.created_at, last_seen: d.last_seen, current: d.id === auth.deviceId })) });
}

/** `POST /v1/me/devices/remove`: signs one of the account's other devices out. The removed device gets 401 and is sent to sign-in. */
export async function handleRemoveDevice(req: Request, env: Env, auth: Auth): Promise<Response> {
  if (!(await accountByWallet(env.DB, auth.walletId))) throw new HttpError(401, 'sign_in_required');
  const body = await readJson<{ device_id?: unknown }>(req, 1024);
  if (typeof body.device_id !== 'string' || body.device_id.length === 0) throw new HttpError(400, 'invalid_device');
  // Signing out this very device is a different action (it keeps the device and gives it a new wallet).
  if (body.device_id === auth.deviceId) throw new HttpError(400, 'use_signout');
  if (!(await removeDevice(env.DB, auth.walletId, body.device_id))) throw new HttpError(404, 'not_found');
  return json({ removed: true });
}
