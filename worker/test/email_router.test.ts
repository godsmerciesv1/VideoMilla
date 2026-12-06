import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../src/env';
import { runDaily } from '../src/lib/cron';
import { sendBrevo, type LoginEmail } from '../src/lib/email_brevo';
import { sendCloudflare } from '../src/lib/email_cloudflare';
import { BREVO_DAILY_LIMIT, releaseQuota, sendLoginEmail, takeQuota } from '../src/lib/email_router';
import { makeApp, setConfig } from './harness';

const db = env.DB;
const msg: LoginEmail = { to: 'person@example.test', subject: 'Your VideoMilla sign-in code', html: '<p>123456</p>', text: '123456' };
const DAY = new Date('2026-11-12T10:00:00Z');
const MONTH = '2026-11';

interface Cf {
  to: string;
  from: { email: string; name: string };
  subject: string;
  html?: string;
  text?: string;
  replyTo?: string;
}

let brevoCalls: Array<{ url: string; headers: Headers; body: Record<string, any> }> = [];
let brevoAnswer: () => Response | Promise<Response>;
let cfCalls: Cf[] = [];
let cfFail: (() => unknown) | null = null;

const appEnv = (extra: Partial<Env> = {}): Env =>
  makeApp({
    BREVO_API_KEY: 'brevo-key',
    EMAIL_FROM: 'login@videomilla.test',
    EMAIL_REPLY_TO: 'help@videomilla.test',
    SEND_EMAIL: {
      send: async (m: Cf) => {
        cfCalls.push(m);
        if (cfFail) throw cfFail();
        return { messageId: 'cf-1' };
      },
    } as unknown as Env['SEND_EMAIL'],
    ...extra,
  }).env;

const count = async (provider: string, window: string): Promise<number> => (await db.prepare('SELECT count FROM email_quota WHERE provider = ? AND window = ?').bind(provider, window).first<{ count: number }>())?.count ?? 0;
const setCount = (provider: string, window: string, n: number) => db.prepare('INSERT INTO email_quota(provider, window, count) VALUES(?1, ?2, ?3) ON CONFLICT(provider, window) DO UPDATE SET count = ?3').bind(provider, window, n).run();

beforeEach(async () => {
  brevoCalls = [];
  cfCalls = [];
  cfFail = null;
  brevoAnswer = () => Response.json({ messageId: '<abc@brevo>' }, { status: 201 });
  await db.prepare('DELETE FROM email_quota').run();
  await db.prepare("DELETE FROM config WHERE key = 'auth'").run();
  vi.stubGlobal('fetch', async (url: string, init: RequestInit = {}) => {
    brevoCalls.push({ url: String(url), headers: new Headers(init.headers), body: JSON.parse(String(init.body ?? '{}')) });
    return brevoAnswer();
  });
});
afterEach(() => vi.unstubAllGlobals());

describe('the quota counter', () => {
  it('takes units until the limit, then refuses; release never goes below zero', async () => {
    expect(await takeQuota(db, 'x', 'w', 2)).toBe(true);
    expect(await takeQuota(db, 'x', 'w', 2)).toBe(true);
    expect(await takeQuota(db, 'x', 'w', 2)).toBe(false);
    await releaseQuota(db, 'x', 'w');
    expect(await count('x', 'w')).toBe(1);
    await releaseQuota(db, 'x', 'w');
    await releaseQuota(db, 'x', 'w');
    expect(await count('x', 'w')).toBe(0);
    expect(await takeQuota(db, 'x', 'w', 2)).toBe(true);
  });

  it('a limit of zero or less takes nothing, even on a fresh window', async () => {
    expect(await takeQuota(db, 'zero', 'w', 0)).toBe(false);
    expect(await takeQuota(db, 'zero', 'w', -3)).toBe(false);
    expect(await count('zero', 'w')).toBe(0);
  });

  it('300 simultaneous takers against a limit of 50 take exactly 50', async () => {
    const r = await Promise.all(Array.from({ length: 300 }, () => takeQuota(db, 'race', 'w', 50)));
    expect(r.filter(Boolean)).toHaveLength(50);
    expect(await count('race', 'w')).toBe(50);
  });
});

describe('choosing the sender (blueprint 52.8)', () => {
  it('under the limit it uses Brevo, with the shape Brevo documents', async () => {
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('brevo');
    expect(cfCalls).toHaveLength(0);
    const c = brevoCalls[0]!;
    expect(c.url).toBe('https://api.brevo.com/v3/smtp/email');
    expect(c.headers.get('api-key')).toBe('brevo-key');
    expect(c.headers.get('content-type')).toBe('application/json');
    expect(c.body).toEqual({ sender: { name: 'VideoMilla', email: 'login@videomilla.test' }, to: [{ email: 'person@example.test' }], subject: msg.subject, htmlContent: msg.html, replyTo: { email: 'help@videomilla.test' } });
    expect(c.body.textContent).toBeUndefined();
    expect(await count('brevo', '2026-11-12')).toBe(1);
  });

  it('the 290th email of the UTC day still goes through Brevo, the 291st through Cloudflare', async () => {
    await setCount('brevo', '2026-11-12', BREVO_DAILY_LIMIT - 1);
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('brevo');
    expect(await count('brevo', '2026-11-12')).toBe(BREVO_DAILY_LIMIT);
    brevoCalls = [];
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('cloudflare');
    expect(brevoCalls).toHaveLength(0);
    expect(cfCalls).toHaveLength(1);
    expect(await count('cloudflare', MONTH)).toBe(1);
  });

  it('at the limit it uses Cloudflare and makes no Brevo call at all', async () => {
    await setCount('brevo', '2026-11-12', BREVO_DAILY_LIMIT);
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('cloudflare');
    expect(brevoCalls).toHaveLength(0);
    expect(cfCalls[0]).toEqual({ to: 'person@example.test', from: { email: 'login@videomilla.test', name: 'VideoMilla' }, subject: msg.subject, html: msg.html, text: msg.text, replyTo: 'help@videomilla.test' });
  });

  it('the Brevo count resets at UTC midnight', async () => {
    await setCount('brevo', '2026-11-12', BREVO_DAILY_LIMIT);
    expect(await sendLoginEmail(appEnv(), msg, new Date('2026-11-12T23:59:59Z'))).toBe('cloudflare');
    expect(await sendLoginEmail(appEnv(), msg, new Date('2026-11-13T00:00:01Z'))).toBe('brevo');
    expect(await count('brevo', '2026-11-13')).toBe(1);
  });

  it('the limit can be changed in config, down to zero', async () => {
    await setConfig('auth', { brevo_daily_limit: 0 });
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('cloudflare');
    await setConfig('auth', { brevo_daily_limit: 2 });
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('brevo');
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('brevo');
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('cloudflare');
    // A nonsense setting is ignored and the default (290) applies.
    await setConfig('auth', { brevo_daily_limit: -5 });
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('brevo');
  });

  it('400 simultaneous emails with a limit of 50 send exactly 50 through Brevo', async () => {
    await setConfig('auth', { brevo_daily_limit: 50 });
    const e = appEnv();
    const results = await Promise.all(Array.from({ length: 400 }, () => sendLoginEmail(e, msg, DAY)));
    expect(results.filter((r) => r === 'brevo')).toHaveLength(50);
    expect(results.filter((r) => r === 'cloudflare')).toHaveLength(350);
    expect(brevoCalls).toHaveLength(50);
    expect(cfCalls).toHaveLength(350);
  });
});

describe('when a sender fails', () => {
  it('Brevo returning an error falls through to Cloudflare once, and gives its unit back', async () => {
    brevoAnswer = () => new Response('{"message":"boom"}', { status: 500 });
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('cloudflare');
    expect(brevoCalls).toHaveLength(1);
    expect(cfCalls).toHaveLength(1);
    expect(await count('brevo', '2026-11-12')).toBe(0);
  });

  it('Brevo being unreachable falls through the same way', async () => {
    vi.stubGlobal('fetch', async () => {
      throw new TypeError('network down');
    });
    expect(await sendLoginEmail(appEnv(), msg, DAY)).toBe('cloudflare');
    expect(await count('brevo', '2026-11-12')).toBe(0);
  });

  it('both failing is a 503 "email_unavailable", with no allowance left used', async () => {
    brevoAnswer = () => new Response('{}', { status: 401 });
    cfFail = () => Object.assign(new Error('sender not verified'), { code: 'E_SENDER_NOT_VERIFIED' });
    await expect(sendLoginEmail(appEnv(), msg, DAY)).rejects.toMatchObject({ status: 503, message: 'email_unavailable' });
    expect(await count('brevo', '2026-11-12')).toBe(0);
    expect(await count('cloudflare', MONTH)).toBe(0);
  });

  it('over the Brevo limit and Cloudflare failing is also a 503: a late email is never sent through Brevo', async () => {
    await setCount('brevo', '2026-11-12', BREVO_DAILY_LIMIT);
    cfFail = () => new Error('down');
    await expect(sendLoginEmail(appEnv(), msg, DAY)).rejects.toMatchObject({ status: 503 });
    expect(brevoCalls).toHaveLength(0);
  });

  it('Brevo not configured is skipped without using its allowance', async () => {
    expect(await sendLoginEmail(appEnv({ BREVO_API_KEY: '' }), msg, DAY)).toBe('cloudflare');
    expect(brevoCalls).toHaveLength(0);
    expect(await count('brevo', '2026-11-12')).toBe(0);
  });

  it('Cloudflare not configured still works through Brevo, and fails clearly without it', async () => {
    expect(await sendLoginEmail(appEnv({ SEND_EMAIL: undefined }), msg, DAY)).toBe('brevo');
    await expect(sendLoginEmail(appEnv({ SEND_EMAIL: undefined, BREVO_API_KEY: '' }), msg, DAY)).rejects.toMatchObject({ status: 503 });
  });

  it('no sender address means nothing can be sent', async () => {
    await expect(sendLoginEmail(appEnv({ EMAIL_FROM: undefined }), msg, DAY)).rejects.toMatchObject({ status: 503 });
    expect(brevoCalls).toHaveLength(0);
  });
});

describe('the two senders on their own', () => {
  it('Brevo leaves out replyTo when none is set, and never sends a second body type', async () => {
    await sendBrevo(appEnv({ EMAIL_REPLY_TO: undefined }), msg);
    expect(brevoCalls[0]!.body.replyTo).toBeUndefined();
    expect(Object.keys(brevoCalls[0]!.body).sort()).toEqual(['htmlContent', 'sender', 'subject', 'to']);
  });

  it('Brevo reports the status of a refusal, and not_configured when it has no key', async () => {
    brevoAnswer = () => new Response('{}', { status: 400 });
    await expect(sendBrevo(appEnv(), msg)).rejects.toMatchObject({ provider: 'brevo', detail: 'http_400' });
    await expect(sendBrevo(appEnv({ BREVO_API_KEY: '' }), msg)).rejects.toMatchObject({ detail: 'not_configured' });
  });

  it('Cloudflare keeps the error code it was given, and leaves out replyTo when none is set', async () => {
    await sendCloudflare(appEnv({ EMAIL_REPLY_TO: undefined }), msg);
    expect('replyTo' in cfCalls[0]!).toBe(false);
    cfFail = () => Object.assign(new Error('x'), { code: 'E_RATE_LIMIT_EXCEEDED' });
    await expect(sendCloudflare(appEnv(), msg)).rejects.toMatchObject({ provider: 'cloudflare', detail: 'E_RATE_LIMIT_EXCEEDED' });
    cfFail = () => 'not an error object';
    await expect(sendCloudflare(appEnv(), msg)).rejects.toMatchObject({ detail: 'failed' });
  });
});

describe('the daily run and the Cloudflare allowance', () => {
  const dailyEnv = (): Env => ({ ...appEnv(), GOOGLE_SA_JSON: '' }) as Env;
  const heartbeat = async () => db.prepare("SELECT last_run FROM heartbeats WHERE job = 'cloudflare_email_over_3000'").first<{ last_run: number }>();

  it('writes a note once the month passes the 3,000 included with the plan', async () => {
    await db.prepare("DELETE FROM heartbeats WHERE job = 'cloudflare_email_over_3000'").run();
    const month = new Date().toISOString().slice(0, 7);
    await setCount('cloudflare', month, 3000);
    await runDaily(dailyEnv());
    expect(await heartbeat()).toBeNull();
    await setCount('cloudflare', month, 3001);
    const r = await runDaily(dailyEnv());
    expect(r.errors).toEqual([]);
    expect((await heartbeat())!.last_run).toBeGreaterThan(0);
  });

  it('removes email counters older than about 40 days and keeps the current month', async () => {
    const month = new Date().toISOString().slice(0, 7);
    await setCount('cloudflare', '2020-01', 5);
    await setCount('cloudflare', month, 7);
    await runDaily(dailyEnv());
    expect(await count('cloudflare', '2020-01')).toBe(0);
    expect(await count('cloudflare', month)).toBe(7);
  });
});
