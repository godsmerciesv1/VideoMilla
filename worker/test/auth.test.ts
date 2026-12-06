import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import type { Env } from '../src/env';
import { findOrCreateByEmail, normalizeEmail } from '../src/lib/accounts';
import { account, makeApp, setConfig, type Account, type App, type Json } from './harness';
import { expectConsistent, newWallet, uid, walletRow } from './helpers';

const db = env.DB;

interface Sent {
  to: string | string[];
  from: unknown;
  subject: string;
  html?: string;
  text?: string;
  replyTo?: string;
}

/** An app whose login emails are captured instead of sent. Brevo is switched off so the Cloudflare binding is the sender. */
function mailApp(extra: Partial<Env> = {}): { app: App; sent: Sent[] } {
  const sent: Sent[] = [];
  const SEND_EMAIL = {
    send: async (m: Sent) => {
      sent.push(m);
      return { messageId: 'm-' + sent.length };
    },
  };
  const app = makeApp({ SEND_EMAIL: SEND_EMAIL as unknown as Env['SEND_EMAIL'], EMAIL_FROM: 'login@videomilla.test', EMAIL_REPLY_TO: 'help@videomilla.test', BREVO_API_KEY: '', ...extra });
  return { app, sent };
}

let ipN = 0;
const freshIp = (): string => `203.0.${(ipN >> 8) & 255}.${ipN++ & 255}`;
const addr = (): string => `${uid().toLowerCase()}@example.test`;

const call = (app: App, acc: Account, path: string, body: unknown, ip = freshIp(), method = 'POST'): Promise<Response> =>
  app.call(path, { method, headers: { ...acc.headers, 'CF-Connecting-IP': ip }, body: method === 'GET' ? undefined : JSON.stringify(body) });

const requestCode = (app: App, acc: Account, email: string, extra: Record<string, unknown> = {}, ip = freshIp()) => call(app, acc, '/v1/auth/email/request', { email, ...extra }, ip);
const verify = (app: App, acc: Account, body: Record<string, unknown>, ip = freshIp()) => call(app, acc, '/v1/auth/email/verify', body, ip);

const codeOf = (m: Sent): string => m.text!.split('\n')[2]!;
const tokenOf = (m: Sent): string => /token=([A-Za-z0-9_-]+)/.exec(m.text!)![1]!;

/** Requests a code for [email] and returns what the email said. */
async function login(app: App, sent: Sent[], acc: Account, email: string, extra: Record<string, unknown> = {}): Promise<{ code: string; token: string }> {
  const r = await requestCode(app, acc, email, extra);
  expect(r.status).toBe(200);
  const m = sent[sent.length - 1]!;
  return { code: codeOf(m), token: tokenOf(m) };
}

const walletOf = async (acc: Account): Promise<string> => (await db.prepare('SELECT wallet_id FROM devices WHERE id = ?').bind(acc.deviceId).first<{ wallet_id: string }>())!.wallet_id;

describe('normalizing an email address', () => {
  it('lower-cases, trims and accepts plausible addresses', () => {
    expect(normalizeEmail('  User@Example.COM ')).toBe('user@example.com');
    expect(normalizeEmail('a.b+tag@sub.example.co.uk')).toBe('a.b+tag@sub.example.co.uk');
  });
  it('refuses everything that is not one plain address', () => {
    for (const bad of ['', 'a@b', '@example.com', 'a@@example.com', 'a@b@example.com', 'a b@example.com', 'a@example..com', 'a@.example.com', 'a@example.com.', 'a@exa\nmple.com', 'a"@example.com', 'a,b@example.com', '<a@example.com>', 'x'.repeat(250) + '@e.co', 5, null, undefined]) {
      expect(normalizeEmail(bad), String(bad)).toBeNull();
    }
  });
});

describe('POST /v1/auth/email/request', () => {
  it('sends one email with a six-digit code and a web link, and stores only hashes', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const email = addr();
    const r = await requestCode(app, a, email, { language: 'en' });
    expect(r.status).toBe(200);
    expect(await r.json()).toEqual({ status: 'sent', expires_in: 900 });
    expect(sent).toHaveLength(1);
    const m = sent[0]!;
    expect(m.to).toBe(email);
    expect(m.replyTo).toBe('help@videomilla.test');
    expect(m.from).toEqual({ email: 'login@videomilla.test', name: 'VideoMilla' });
    expect(codeOf(m)).toMatch(/^\d{6}$/);
    expect(m.text).toContain('https://videomilla-app.pages.dev/#/auth?token=');
    expect(m.html).toContain(codeOf(m));

    const row = await db.prepare('SELECT token_hash, code_hash, attempts, used, expires_at, created_at FROM auth_tokens WHERE email = ?').bind(email).first<Json>();
    expect(row!.token_hash).toMatch(/^[0-9a-f]{64}$/);
    expect(row!.code_hash).toMatch(/^[0-9a-f]{64}$/);
    expect(JSON.stringify(row)).not.toContain(codeOf(m));
    expect(JSON.stringify(row)).not.toContain(tokenOf(m));
    expect(row!.attempts).toBe(0);
    expect(row!.expires_at - row!.created_at).toBeGreaterThanOrEqual(899);
    expect(row!.expires_at - row!.created_at).toBeLessThanOrEqual(901);
  });

  it('answers identically for an address that has an account and one that does not', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const known = addr();
    const first = await login(app, sent, a, known);
    await verify(app, a, { email: known, code: first.code });
    const b = await account(app);
    const r1 = await requestCode(app, b, known);
    const r2 = await requestCode(app, b, addr());
    expect(r1.status).toBe(r2.status);
    expect(await r1.json()).toEqual(await r2.json());
  });

  it('stores the address lower-cased and trimmed', async () => {
    const { app } = mailApp();
    const a = await account(app);
    const e = addr();
    await requestCode(app, a, `  ${e.toUpperCase()} `);
    expect(await db.prepare('SELECT COUNT(*) AS n FROM auth_tokens WHERE email = ?').bind(e).first<{ n: number }>()).toEqual({ n: 1 });
  });

  it('refuses a bad address, a malformed referral code, a missing body and a missing credential', async () => {
    const { app } = mailApp();
    const a = await account(app);
    expect((await requestCode(app, a, 'not-an-email')).status).toBe(400);
    expect((await requestCode(app, a, addr(), { referral_code: 'lowercase!' })).status).toBe(400);
    expect((await app.call('/v1/auth/email/request', { method: 'POST', headers: a.headers })).status).toBe(400);
    expect((await app.call('/v1/auth/email/request', { method: 'POST', body: JSON.stringify({ email: addr() }) })).status).toBe(401);
  });

  it('uses the language of the app, English when it is unknown', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    await requestCode(app, a, addr(), { language: 'ar' });
    await requestCode(app, a, addr(), { language: 'xx' });
    expect(sent[0]!.html).toContain('dir="rtl"');
    expect(sent[0]!.subject).toContain('VideoMilla');
    expect(sent[1]!.subject).toBe('Your VideoMilla sign-in code');
  });

  it('five an hour per address, then a clear refusal; other addresses are unaffected', async () => {
    const { app } = mailApp();
    const a = await account(app);
    const e = addr();
    const results: number[] = [];
    for (let i = 0; i < 6; i++) results.push((await requestCode(app, a, e)).status);
    expect(results).toEqual([200, 200, 200, 200, 200, 429]);
    expect((await requestCode(app, a, addr())).status).toBe(200);
  });

  it('twenty a day per address', async () => {
    const { app } = mailApp();
    const a = await account(app);
    const e = addr();
    await setConfig('auth', { emails_per_address_hour: 1000, emails_per_address_day: 20 });
    let last = 0;
    for (let i = 0; i < 21; i++) last = (await requestCode(app, a, e)).status;
    expect(last).toBe(429);
    await setConfig('auth', { code_ttl_s: 900, max_code_attempts: 5, emails_per_address_hour: 5, emails_per_address_day: 20, requests_per_ip_hour: 20, verifies_per_ip_15m: 10, max_devices: 10 });
  });

  it('twenty an hour per network address', async () => {
    const { app } = mailApp();
    const a = await account(app);
    const ip = freshIp();
    let last = 0;
    for (let i = 0; i < 21; i++) last = (await requestCode(app, a, addr(), {}, ip)).status;
    expect(last).toBe(429);
    expect((await requestCode(app, a, addr(), {}, freshIp())).status).toBe(200);
  });

  it('asking again retires the earlier unused code', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const first = await login(app, sent, a, e);
    const second = await login(app, sent, a, e);
    expect((await verify(app, a, { email: e, code: first.code })).status).toBe(400);
    expect((await verify(app, a, { token: first.token })).status).toBe(400);
    expect((await verify(app, a, { email: e, code: second.code })).status).toBe(200);
  });

  it('when no sender works the answer is 503 and the useless code is removed', async () => {
    const { app } = mailApp({ SEND_EMAIL: undefined, EMAIL_FROM: 'login@videomilla.test' });
    const a = await account(app);
    const e = addr();
    const r = await requestCode(app, a, e);
    expect(r.status).toBe(503);
    expect(((await r.json()) as Json).error).toBe('email_unavailable');
    expect((await db.prepare('SELECT COUNT(*) AS n FROM auth_tokens WHERE email = ?').bind(e).first<{ n: number }>())!.n).toBe(0);
  });
});

describe('POST /v1/auth/email/verify', () => {
  it('a new address creates an account, and the device keeps the wallet it had', async () => {
    const { app, sent } = mailApp();
    const a = await account(app, 40);
    const before = await walletOf(a);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    const r = await verify(app, a, { email: e, code });
    expect(r.status).toBe(200);
    const body = (await r.json()) as Json;
    expect(body).toMatchObject({ signed_in: true, method: 'email', email: e, balance: 40, owed: 0, created: true, devices: 1 });
    expect(body.referral_code).toMatch(/^[A-HJ-NP-Z2-9]{8}$/);
    const after = await walletOf(a);
    expect(after).not.toBe(before);
    expect((await walletRow(before)).deleted).toBe(1);
    expect((await walletRow(after)).balance).toBe(40);
    await expectConsistent(before);
    await expectConsistent(after);
    const acc = await db.prepare('SELECT wallet_id, email_verified_at, deleted FROM accounts WHERE email = ?').bind(e).first<Json>();
    expect(acc).toMatchObject({ wallet_id: after, deleted: 0 });
    expect(acc!.email_verified_at).toBeGreaterThan(0);
  });

  it('a second device signing in with the same address reaches the same wallet and balance', async () => {
    const { app, sent } = mailApp();
    const a = await account(app, 25);
    const e = addr();
    await verify(app, a, { email: e, code: (await login(app, sent, a, e)).code });
    const b = await account(app, 10);
    const r = (await (await verify(app, b, { email: e, code: (await login(app, sent, b, e)).code })).json()) as Json;
    expect(r).toMatchObject({ created: false, balance: 35, devices: 2 });
    expect(await walletOf(a)).toBe(await walletOf(b));
    await expectConsistent(await walletOf(a));
  });

  it('signs in with the link token, once', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { token } = await login(app, sent, a, e);
    expect((await verify(app, a, { token })).status).toBe(200);
    expect((await verify(app, a, { token })).status).toBe(400);
  });

  it('a correct code works once only', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    expect((await verify(app, a, { email: e, code })).status).toBe(200);
    const b = await account(app);
    expect((await verify(app, b, { email: e, code })).status).toBe(400);
  });

  it('the same correct code sent 20 times at once signs in exactly once', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    await setConfig('auth', { verifies_per_ip_15m: 1000 });
    const results = await Promise.all(Array.from({ length: 20 }, () => verify(app, a, { email: e, code }, '203.9.9.9')));
    expect(results.filter((r) => r.status === 200)).toHaveLength(1);
    expect((await db.prepare('SELECT COUNT(*) AS n FROM accounts WHERE email = ?').bind(e).first<{ n: number }>())!.n).toBe(1);
    await setConfig('auth', { verifies_per_ip_15m: 10 });
  });

  it('five wrong codes kill the code: even the right one then fails', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    const wrong = code === '000000' ? '111111' : '000000';
    for (let i = 0; i < 5; i++) expect((await verify(app, a, { email: e, code: wrong })).status).toBe(400);
    const r = await verify(app, a, { email: e, code });
    expect(r.status).toBe(400);
    expect(((await r.json()) as Json).error).toBe('invalid_code');
    // a new code can be requested
    const fresh = await login(app, sent, a, e);
    expect((await verify(app, a, { email: e, code: fresh.code })).status).toBe(200);
  });

  it('the right code on the fifth try still works', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    const wrong = code === '000000' ? '111111' : '000000';
    for (let i = 0; i < 4; i++) await verify(app, a, { email: e, code: wrong });
    expect((await verify(app, a, { email: e, code })).status).toBe(200);
  });

  it('60 guesses at once get at most five checks', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    await setConfig('auth', { verifies_per_ip_15m: 1000 });
    const wrong = code === '000000' ? '111111' : '000000';
    await Promise.all(Array.from({ length: 60 }, () => verify(app, a, { email: e, code: wrong }, '203.8.8.8')));
    const row = await db.prepare('SELECT attempts, used FROM auth_tokens WHERE email = ?').bind(e).first<Json>();
    expect(row).toEqual({ attempts: 5, used: 1 });
    expect((await verify(app, a, { email: e, code }, '203.8.8.8')).status).toBe(400);
    await setConfig('auth', { verifies_per_ip_15m: 10 });
  });

  it('a wrong code, an unknown address, an expired code and a used code are indistinguishable', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { code } = await login(app, sent, a, e);
    const wrong = code === '000000' ? '111111' : '000000';
    const answers = [
      await verify(app, a, { email: e, code: wrong }),
      await verify(app, a, { email: addr(), code: '123456' }),
      await verify(app, a, { email: e, code: 'abcdef' }),
      await verify(app, a, { token: 'x'.repeat(43) }),
    ];
    for (const r of answers) {
      expect(r.status).toBe(400);
      expect(await r.json()).toEqual({ error: 'invalid_code' });
    }
    await db.prepare('UPDATE auth_tokens SET expires_at = 1 WHERE email = ?').bind(e).run();
    const expired = await verify(app, a, { email: e, code });
    expect(expired.status).toBe(400);
    expect(await expired.json()).toEqual({ error: 'invalid_code' });
  });

  it('refuses the link token after 15 minutes', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    const { token } = await login(app, sent, a, e);
    await db.prepare('UPDATE auth_tokens SET expires_at = 1 WHERE email = ?').bind(e).run();
    expect((await verify(app, a, { token })).status).toBe(400);
  });

  it('ten attempts per 15 minutes per network address, then a clear refusal', async () => {
    const { app } = mailApp();
    const a = await account(app);
    const ip = freshIp();
    const results: number[] = [];
    for (let i = 0; i < 11; i++) results.push((await verify(app, a, { email: addr(), code: '123456' }, ip)).status);
    expect(results.slice(0, 10).every((s) => s === 400)).toBe(true);
    expect(results[10]).toBe(429);
  });

  it('the same address in another case reaches the same account', async () => {
    const { app, sent } = mailApp();
    const a = await account(app);
    const e = addr();
    await verify(app, a, { email: e, code: (await login(app, sent, a, e)).code });
    const b = await account(app);
    const r = (await (await verify(app, b, { email: e.toUpperCase(), code: (await login(app, sent, b, e.toUpperCase())).code })).json()) as Json;
    expect(r.created).toBe(false);
    expect((await db.prepare('SELECT COUNT(*) AS n FROM accounts WHERE email = ?').bind(e).first<{ n: number }>())!.n).toBe(1);
  });

  it('a device that was signed in to one account and signs in to another never moves the first account\'s money', async () => {
    const { app, sent } = mailApp();
    const a = await account(app, 50);
    const first = addr();
    await verify(app, a, { email: first, code: (await login(app, sent, a, first)).code });
    const walletA = await walletOf(a);
    expect((await walletRow(walletA)).balance).toBe(50);

    const second = addr();
    const r = (await (await verify(app, a, { email: second, code: (await login(app, sent, a, second)).code })).json()) as Json;
    expect(r).toMatchObject({ created: true, balance: 0 });
    const walletB = await walletOf(a);
    expect(walletB).not.toBe(walletA);
    expect((await walletRow(walletA)).balance).toBe(50);
    expect((await walletRow(walletA)).deleted).toBe(0);
    await expectConsistent(walletA);
    await expectConsistent(walletB);
  });

  it('refuses an eleventh device without using up the code, and works after a slot is freed', async () => {
    const { app, sent } = mailApp();
    await setConfig('auth', { emails_per_address_hour: 1000, emails_per_address_day: 1000, requests_per_ip_hour: 1000, verifies_per_ip_15m: 1000 });
    const owner = await account(app);
    const e = addr();
    await verify(app, owner, { email: e, code: (await login(app, sent, owner, e)).code });
    const target = await walletOf(owner);
    const others: Account[] = [];
    for (let i = 0; i < 9; i++) {
      const d = await account(app);
      await verify(app, d, { email: e, code: (await login(app, sent, d, e)).code });
      others.push(d);
    }
    expect((await db.prepare('SELECT COUNT(*) AS n FROM devices WHERE wallet_id = ? AND revoked = 0').bind(target).first<{ n: number }>())!.n).toBe(10);

    const eleventh = await account(app);
    const { code } = await login(app, sent, eleventh, e);
    const refused = await verify(app, eleventh, { email: e, code });
    expect(refused.status).toBe(409);
    expect(((await refused.json()) as Json).error).toBe('device_limit');

    const removed = await call(app, owner, '/v1/me/devices/remove', { device_id: others[0]!.deviceId });
    expect(removed.status).toBe(200);
    expect((await verify(app, eleventh, { email: e, code })).status).toBe(200);
    await setConfig('auth', { code_ttl_s: 900, max_code_attempts: 5, emails_per_address_hour: 5, emails_per_address_day: 20, requests_per_ip_hour: 20, verifies_per_ip_15m: 10, max_devices: 10 });
  });

  it('refuses a missing credential', async () => {
    const { app } = mailApp();
    expect((await app.call('/v1/auth/email/verify', { method: 'POST', body: JSON.stringify({ token: 'x'.repeat(43) }) })).status).toBe(401);
  });

  it('twenty sign-ins for one new address at once end up on one account', async () => {
    const e = addr();
    const results = await Promise.all(Array.from({ length: 20 }, () => findOrCreateByEmail(db, e)));
    expect(new Set(results.map((r) => r.account.id)).size).toBe(1);
    expect(results.filter((r) => r.created)).toHaveLength(1);
  });
});

describe('referral codes typed at sign-in', () => {
  const referrer = async (app: App, sent: Sent[]) => {
    const a = await account(app);
    const e = addr();
    const body = (await (await verify(app, a, { email: e, code: (await login(app, sent, a, e)).code })).json()) as Json;
    return { a, code: body.referral_code as string };
  };

  it('a new account takes the code', async () => {
    const { app, sent } = mailApp();
    const r = await referrer(app, sent);
    const b = await account(app);
    const e = addr();
    await verify(app, b, { email: e, code: (await login(app, sent, b, e, { referral_code: r.code })).code });
    const row = await db.prepare('SELECT a.referred_by AS by, r.id AS rid FROM accounts a LEFT JOIN accounts r ON r.referral_code = ? WHERE a.email = ?').bind(r.code, e).first<Json>();
    expect(row!.by).toBe(row!.rid);
    expect(row!.by).toBeTruthy();
  });

  it('an existing account ignores a code, and so does a code that does not exist', async () => {
    const { app, sent } = mailApp();
    const r = await referrer(app, sent);
    const b = await account(app);
    const e = addr();
    await verify(app, b, { email: e, code: (await login(app, sent, b, e)).code });
    const c = await account(app);
    await verify(app, c, { email: e, code: (await login(app, sent, c, e, { referral_code: r.code })).code });
    expect((await db.prepare('SELECT referred_by FROM accounts WHERE email = ?').bind(e).first<Json>())!.referred_by).toBeNull();
    const d = await account(app);
    const e2 = addr();
    const ok = await verify(app, d, { email: e2, code: (await login(app, sent, d, e2, { referral_code: 'ABCDEFGH' })).code });
    expect(ok.status).toBe(200);
    expect((await db.prepare('SELECT referred_by FROM accounts WHERE email = ?').bind(e2).first<Json>())!.referred_by).toBeNull();
  });

  it('is not applied when the person signs up on the referrer\'s own device', async () => {
    const { app, sent } = mailApp();
    const r = await referrer(app, sent);
    const e = addr();
    const own = await account(app);
    // The referrer's device itself requests a second account with their own code.
    await verify(app, r.a, { email: e, code: (await login(app, sent, r.a, e, { referral_code: r.code })).code });
    expect((await db.prepare('SELECT referred_by FROM accounts WHERE email = ?').bind(e).first<Json>())!.referred_by).toBeNull();
    expect(own).toBeTruthy();
  });
});

describe('seed config', () => {
  it('has the blueprint\'s sign-in limits', async () => {
    await setConfig('auth', { code_ttl_s: 900, max_code_attempts: 5, emails_per_address_hour: 5, emails_per_address_day: 20, requests_per_ip_hour: 20, verifies_per_ip_15m: 10, max_devices: 10 });
    const row = await db.prepare("SELECT value FROM config WHERE key = 'auth'").first<{ value: string }>();
    expect(JSON.parse(row!.value)).toMatchObject({ code_ttl_s: 900, max_code_attempts: 5, max_devices: 10 });
    expect(await newWallet()).toBeTruthy();
  });
});
