import type { Env } from '../env';
import { cfg } from '../routes/config';
import { EmailSendError, sendBrevo, type LoginEmail } from './email_brevo';
import { sendCloudflare } from './email_cloudflare';
import { HttpError } from './http';

export type { LoginEmail };

/** Brevo's free plan allows 300 a day (resetting at 00:00 UTC); the router stops at 290. Config `auth.brevo_daily_limit` can change it. */
export const BREVO_DAILY_LIMIT = 290;

/**
 * Takes one unit of [provider]'s allowance for [window] if it is under [limit]. One atomic conditional upsert; the
 * changed-row count says whether it was taken. Two simultaneous callers can never both take the last unit.
 */
export async function takeQuota(db: D1Database, provider: string, window: string, limit: number): Promise<boolean> {
  // The upsert's `WHERE count < limit` only guards an existing row; a fresh row is inserted at 1, so a limit below 1 is refused here.
  if (limit < 1) return false;
  const r = await db
    .prepare(
      `INSERT INTO email_quota(provider, window, count) VALUES(?1, ?2, 1)
       ON CONFLICT(provider, window) DO UPDATE SET count = count + 1 WHERE count < ?3`,
    )
    .bind(provider, window, limit)
    .run();
  return (r.meta.changes ?? 0) === 1;
}

/** Gives back a unit that was taken but not used (the send failed). Never below zero. */
export async function releaseQuota(db: D1Database, provider: string, window: string): Promise<void> {
  await db.prepare('UPDATE email_quota SET count = MAX(count - 1, 0) WHERE provider = ? AND window = ?').bind(provider, window).run();
}

async function brevoLimit(db: D1Database): Promise<number> {
  const auth = (await cfg<Record<string, unknown>>(db, 'auth')) ?? {};
  const v = auth.brevo_daily_limit;
  return typeof v === 'number' && Number.isInteger(v) && v >= 0 ? v : BREVO_DAILY_LIMIT;
}

/**
 * Sends one login email (blueprint 52.8). Brevo is first while its UTC-day count is under the limit; Cloudflare Email
 * Service takes the rest and anything Brevo fails to send. The switch is decided by the counter BEFORE sending, not by
 * an error, because Brevo does not reject mail over its allowance: it holds it in a retry queue, and a login code that
 * arrives late is useless. If Brevo is not configured it is skipped without using its allowance. If both senders fail
 * the answer is 503 `email_unavailable` and the app offers Google sign-in. Returns which sender delivered.
 */
export async function sendLoginEmail(env: Env, msg: LoginEmail, now: Date = new Date()): Promise<'brevo' | 'cloudflare'> {
  const day = now.toISOString().slice(0, 10);
  if (env.BREVO_API_KEY && (await takeQuota(env.DB, 'brevo', day, await brevoLimit(env.DB)))) {
    try {
      await sendBrevo(env, msg);
      return 'brevo';
    } catch (e) {
      if (!(e instanceof EmailSendError)) throw e;
      await releaseQuota(env.DB, 'brevo', day);
    }
  }
  const month = day.slice(0, 7);
  // Counted so the daily run can note when the 3,000 a month included with the plan are passed.
  await takeQuota(env.DB, 'cloudflare', month, Number.MAX_SAFE_INTEGER);
  try {
    await sendCloudflare(env, msg);
    return 'cloudflare';
  } catch (e) {
    if (!(e instanceof EmailSendError)) throw e;
    await releaseQuota(env.DB, 'cloudflare', month);
    throw new HttpError(503, 'email_unavailable');
  }
}
