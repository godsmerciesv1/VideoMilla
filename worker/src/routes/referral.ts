import type { Env } from '../env';
import type { Auth } from '../lib/auth';
import { accountByWallet } from '../lib/accounts';
import { HttpError, json, readJson } from '../lib/http';
import { hit } from '../lib/rate_limit';
import { applyReferralCode, isReferralCodeShape, referralSummary } from '../lib/referrals';
import { normalizeCode } from '../lib/tokens';

async function signedInAccount(env: Env, auth: Auth) {
  const account = await accountByWallet(env.DB, auth.walletId);
  if (!account) throw new HttpError(401, 'sign_in_required');
  return account;
}

/** `GET /v1/referral`: the account's code, how many people used it, and the bonus credits pending and paid. */
export async function handleReferralSummary(env: Env, auth: Auth): Promise<Response> {
  return json(await referralSummary(env.DB, await signedInAccount(env, auth)));
}

/**
 * `POST /v1/referral/apply` (blueprint F288): records who referred this account. Only an account with no purchase and no
 * referrer yet can take a code, and never its own. Existence of a code is revealed only as "invalid".
 */
export async function handleReferralApply(req: Request, env: Env, auth: Auth): Promise<Response> {
  const account = await signedInAccount(env, auth);
  if (!(await hit(env.DB, `refapply:${auth.walletId}`, 20, 3600)).allowed) throw new HttpError(429, 'rate_limited');
  const body = await readJson<{ code?: unknown }>(req, 1024);
  const code = typeof body.code === 'string' ? normalizeCode(body.code) : '';
  if (!isReferralCodeShape(code)) throw new HttpError(400, 'invalid_code');
  const result = await applyReferralCode(env.DB, { accountId: account.id, walletId: account.wallet_id, deviceId: auth.deviceId, code });
  if (result === 'applied') return json({ status: 'applied' });
  if (result === 'invalid') throw new HttpError(400, 'invalid_code');
  throw new HttpError(409, result);
}
