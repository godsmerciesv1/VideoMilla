import type { Env } from '../env';
import type { Auth } from './auth';
import { cfg } from '../routes/config';
import { accountByWallet } from './accounts';
import { aiText, firstJsonObject } from './ai_text';
import { HttpError } from './http';
import { pickVisionModels } from './provider_router';

/**
 * Cartoon Me (blueprint Section 55): a signed-in adult's own face, drawn only in the four cartoon styles.
 * Off until turned on, separately for Android (`cartoon_me_enabled`) and the web (`cartoon_me_web_enabled`). The photo is held only in memory.
 */
/** 0 means no limit: people pay for every portrait (D-235). Config can bring a limit back. */
export const DEFAULT_PORTRAITS_PER_30_DAYS = 0;

export const SELF_QUESTION =
  'You are checking a reference picture that a person says is a photo of themselves. Answer with JSON only: ' +
  '{"faces": <number of human faces>, "minor": true or false, "explicit": true or false}. ' +
  '"faces" counts every photographed human face, including small ones in the background. ' +
  '"minor" is true if any person could be under 18; answer true when unsure. ' +
  '"explicit" is true when the picture shows nudity, sexual content or graphic violence.';

export async function cartoonMeOn(db: D1Database, platform: string): Promise<boolean> {
  const flags = (await cfg<Record<string, unknown>>(db, 'flags')) ?? {};
  return flags[platform === 'web' ? 'cartoon_me_web_enabled' : 'cartoon_me_enabled'] === true;
}

/** The flag is on and the person is signed in. Returns the account. */
export async function requireCartoonMeAccount(env: Env, auth: Auth) {
  if (!(await cartoonMeOn(env.DB, auth.platform))) throw new HttpError(403, 'cartoon_me_disabled');
  const account = await accountByWallet(env.DB, auth.walletId);
  if (!account) throw new HttpError(401, 'sign_in_required');
  return account;
}

/** As above, and the person has confirmed this is their own face and they are 18 or older. */
export async function requireAttested(env: Env, auth: Auth) {
  const account = await requireCartoonMeAccount(env, auth);
  if (account.adult_attested_at == null) throw new HttpError(403, 'attestation_required');
  return account;
}

export type SelfReason = 'no_face' | 'many_faces' | 'minor' | 'explicit';

type Runner = { run(model: string, input: unknown): Promise<unknown> };

/**
 * Both vision models must answer and both must see exactly one adult face and nothing explicit.
 * Stricter than the ordinary reference check: a missing or unreadable answer fails closed.
 */
export async function checkSelfie(env: Env, b64: string, mime: string): Promise<SelfReason | null> {
  const url = `data:${mime};base64,${b64}`;
  const ai = env.AI as unknown as Runner;
  const models = await pickVisionModels(env.DB);
  const answers = await Promise.all(
    models.map(async (model) => {
      try {
        const base = {
          messages: [{ role: 'user', content: [{ type: 'text', text: SELF_QUESTION }, { type: 'image_url', image_url: { url } }] }],
          max_tokens: 60,
          temperature: 0,
        };
        const input = model.includes('gemma-4') ? { ...base, chat_template_kwargs: { enable_thinking: false } } : base;
        const j = firstJsonObject(aiText(await ai.run(model, input)));
        return j && typeof j.faces === 'number' && typeof j.minor === 'boolean' && typeof j.explicit === 'boolean'
          ? { faces: j.faces, minor: j.minor, explicit: j.explicit }
          : null;
      } catch {
        return null;
      }
    }),
  );
  const ok = answers.filter((a): a is { faces: number; minor: boolean; explicit: boolean } => a !== null);
  if (ok.length === 0 || ok.length !== answers.length) throw new HttpError(503, 'check_unavailable');
  if (ok.some((a) => a.explicit)) return 'explicit';
  if (ok.some((a) => a.minor)) return 'minor';
  if (ok.some((a) => a.faces < 1)) return 'no_face';
  if (ok.some((a) => a.faces !== 1)) return 'many_faces';
  return null;
}

const dayString = (offsetDays: number): string => new Date(Date.now() - offsetDays * 86_400_000).toISOString().slice(0, 10);
const selfKey = (accountId: string, day: string): string => `self:${accountId}:${day}`;

async function selfLimit(db: D1Database): Promise<number> {
  const c = (await cfg<Record<string, unknown>>(db, 'cartoon_me')) ?? {};
  return typeof c.portraits_per_30_days === 'number' ? c.portraits_per_30_days : DEFAULT_PORTRAITS_PER_30_DAYS;
}

/** Takes one portrait from the rolling 30-day allowance in a single atomic statement. */
export async function takeSelfPortrait(db: D1Database, accountId: string): Promise<boolean> {
  const limit = await selfLimit(db);
  if (limit <= 0) return true;
  const today = dayString(0);
  const used = 'SELECT COALESCE(SUM(count), 0) FROM counters WHERE key >= ?3 AND key <= ?4';
  const r = await db
    .prepare(
      `INSERT INTO counters(key, window, count) SELECT ?1, ?2, 1 WHERE (${used}) < ?5
       ON CONFLICT(key) DO UPDATE SET count = count + 1 WHERE (${used}) < ?5`,
    )
    .bind(selfKey(accountId, today), today, selfKey(accountId, dayString(29)), selfKey(accountId, '9999'), limit)
    .run();
  return (r.meta.changes ?? 0) === 1;
}

export async function releaseSelfPortrait(db: D1Database, accountId: string): Promise<void> {
  await db.prepare('UPDATE counters SET count = MAX(count - 1, 0) WHERE key = ?').bind(selfKey(accountId, dayString(0))).run();
}
