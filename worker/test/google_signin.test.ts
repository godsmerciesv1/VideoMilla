import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { clearGoogleCertCache, googleClientIds, verifyGoogleIdToken } from '../src/routes/auth_google';
import { account, makeApp, setConfig, type Account, type App, type Json } from './harness';
import { expectConsistent, uid, walletRow } from './helpers';

const db = env.DB;
const WEB = 'web-client.apps.test';
const ANDROID = 'android-client.apps.test';
const CERTS = 'https://www.googleapis.com/oauth2/v3/certs';

const b64u = (b: ArrayBuffer | Uint8Array | string): string => {
  const bytes = typeof b === 'string' ? new TextEncoder().encode(b) : new Uint8Array(b);
  let s = '';
  for (const x of bytes) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
};

interface TestKey {
  kid: string;
  pair: CryptoKeyPair;
  jwk: { kid: string; kty: string; alg: string; use: string; n: string; e: string };
}

async function makeKey(kid: string): Promise<TestKey> {
  const pair = (await crypto.subtle.generateKey({ name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
  const j = (await crypto.subtle.exportKey('jwk', pair.publicKey)) as JsonWebKey;
  return { kid, pair, jwk: { kid, kty: 'RSA', alg: 'RS256', use: 'sig', n: j.n!, e: j.e! } };
}

const now = (): number => Math.floor(Date.now() / 1000);

async function sign(key: TestKey, payload: Record<string, unknown>, header: Record<string, unknown> = { alg: 'RS256', kid: key.kid, typ: 'JWT' }): Promise<string> {
  const h = b64u(JSON.stringify(header));
  const p = b64u(JSON.stringify(payload));
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key.pair.privateKey, new TextEncoder().encode(`${h}.${p}`));
  return `${h}.${p}.${b64u(sig)}`;
}

const claims = (over: Record<string, unknown> = {}): Record<string, unknown> => ({
  iss: 'https://accounts.google.com',
  aud: WEB,
  sub: 'sub-' + uid(),
  email: `${uid().toLowerCase()}@gmail.com`,
  email_verified: true,
  iat: now() - 10,
  exp: now() + 3600,
  ...over,
});

let key1: TestKey;
let key2: TestKey;
let served: TestKey[] = [];
let certFetches = 0;
let certStatus = 200;
let app: App;
let ipN = 0;
const freshIp = (): string => `198.18.${(ipN >> 8) & 255}.${ipN++ & 255}`;

beforeEach(async () => {
  key1 ??= await makeKey('kid-one');
  key2 ??= await makeKey('kid-two');
  served = [key1];
  certFetches = 0;
  certStatus = 200;
  clearGoogleCertCache();
  vi.stubGlobal('fetch', async (url: string) => {
    if (String(url) !== CERTS) throw new Error('unexpected fetch ' + url);
    certFetches++;
    return certStatus === 200 ? Response.json({ keys: served.map((k) => k.jwk) }) : new Response('{}', { status: certStatus });
  });
  app = makeApp({ GOOGLE_OAUTH_CLIENT_IDS: `${WEB}, ${ANDROID}` });
  await setConfig('flags', { purchases_enabled: false, cartoon_me_enabled: false, google_signin_enabled: true });
});
afterEach(() => vi.unstubAllGlobals());

const ids = [WEB, ANDROID];

describe('verifying a Google ID token', () => {
  it('accepts a good token and returns the subject and the lower-cased email', async () => {
    const c = claims({ email: 'Mixed.Case@Gmail.COM' });
    expect(await verifyGoogleIdToken(await sign(key1, c), ids)).toEqual({ sub: c.sub, email: 'mixed.case@gmail.com', authoritative: true });
  });

  it('accepts either configured client id, the other issuer spelling, and email_verified as the text "true"', async () => {
    expect(await verifyGoogleIdToken(await sign(key1, claims({ aud: ANDROID })), ids)).not.toBeNull();
    expect(await verifyGoogleIdToken(await sign(key1, claims({ iss: 'accounts.google.com' })), ids)).not.toBeNull();
    expect(await verifyGoogleIdToken(await sign(key1, claims({ email_verified: 'true' })), ids)).not.toBeNull();
  });

  it('refuses every wrong claim, giving nothing away', async () => {
    const bad: Array<[string, Record<string, unknown>]> = [
      ['other audience', claims({ aud: 'someone-else.apps.test' })],
      ['audience as a list', claims({ aud: [WEB] })],
      ['other issuer', claims({ iss: 'https://evil.example' })],
      ['expired', claims({ exp: now() - 120 })],
      ['issued in the future', claims({ iat: now() + 600 })],
      ['email not verified', claims({ email_verified: false })],
      ['email_verified missing', claims({ email_verified: undefined })],
      ['no email', claims({ email: undefined })],
      ['bad email', claims({ email: 'nope' })],
      ['no subject', claims({ sub: '' })],
      ['exp not a number', claims({ exp: '9999999999' })],
    ];
    for (const [name, payload] of bad) expect(await verifyGoogleIdToken(await sign(key1, payload), ids), name).toBeNull();
  });

  it('says whether Google is authoritative for the address: Gmail and Workspace (hd) are, other addresses are not', async () => {
    const check = async (over: Record<string, unknown>) => (await verifyGoogleIdToken(await sign(key1, claims(over)), ids))!.authoritative;
    expect(await check({ email: 'a@gmail.com' })).toBe(true);
    expect(await check({ email: 'a@googlemail.com' })).toBe(true);
    expect(await check({ email: 'a@company.test', hd: 'company.test' })).toBe(true);
    expect(await check({ email: 'a@company.test' })).toBe(false);
    expect(await check({ email: 'a@company.test', hd: '' })).toBe(false);
    expect(await check({ email: 'a@notgmail.com' })).toBe(false);
    expect(await check({ email: 'a@gmail.com.evil.test' })).toBe(false);
  });

  it('tolerates a minute of clock difference, no more', async () => {
    expect(await verifyGoogleIdToken(await sign(key1, claims({ exp: now() - 30 })), ids)).not.toBeNull();
    expect(await verifyGoogleIdToken(await sign(key1, claims({ iat: now() + 30 })), ids)).not.toBeNull();
    expect(await verifyGoogleIdToken(await sign(key1, claims({ exp: now() - 61 })), ids)).toBeNull();
  });

  it('refuses a token signed with a different key, a changed payload, or an unsigned token', async () => {
    const forged = await makeKey('kid-one');
    expect(await verifyGoogleIdToken(await sign(forged, claims()), ids)).toBeNull();
    const good = await sign(key1, claims());
    const [h, , s] = good.split('.') as [string, string, string];
    expect(await verifyGoogleIdToken(`${h}.${b64u(JSON.stringify(claims({ email: 'attacker@gmail.com' })))}.${s}`, ids)).toBeNull();
    expect(await verifyGoogleIdToken(`${h}.${b64u(JSON.stringify(claims()))}.`, ids)).toBeNull();
  });

  it('refuses another algorithm, a missing kid and malformed tokens', async () => {
    expect(await verifyGoogleIdToken(await sign(key1, claims(), { alg: 'none', kid: 'kid-one' }), ids)).toBeNull();
    expect(await verifyGoogleIdToken(await sign(key1, claims(), { alg: 'HS256', kid: 'kid-one' }), ids)).toBeNull();
    expect(await verifyGoogleIdToken(await sign(key1, claims(), { alg: 'RS256' }), ids)).toBeNull();
    for (const t of ['', 'abc', 'a.b', 'a.b.c.d', '!!!.???.***', 'x'.repeat(5000)]) expect(await verifyGoogleIdToken(t, ids), t.slice(0, 10)).toBeNull();
  });

  it('refuses everything when no client id is configured', async () => {
    expect(await verifyGoogleIdToken(await sign(key1, claims()), [])).toBeNull();
    expect(googleClientIds({ GOOGLE_OAUTH_CLIENT_IDS: ' a , ,b ' } as never)).toEqual(['a', 'b']);
    expect(googleClientIds({} as never)).toEqual([]);
  });

  it('caches Google\'s keys for an hour, and re-fetches once for an unknown key id', async () => {
    await verifyGoogleIdToken(await sign(key1, claims()), ids);
    await verifyGoogleIdToken(await sign(key1, claims()), ids);
    expect(certFetches).toBe(1);
    expect(await verifyGoogleIdToken(await sign(key2, claims()), ids)).toBeNull();
    expect(certFetches).toBe(2);
    served = [key1, key2];
    expect(await verifyGoogleIdToken(await sign(key2, claims()), ids)).not.toBeNull();
    expect(certFetches).toBe(3);
  });

  it('a Google outage is a 503, not a refusal of the person', async () => {
    certStatus = 500;
    await expect(verifyGoogleIdToken(await sign(key1, claims()), ids)).rejects.toMatchObject({ status: 503 });
    certStatus = 200;
    served = [];
    clearGoogleCertCache();
    await expect(verifyGoogleIdToken(await sign(key1, claims()), ids)).rejects.toMatchObject({ status: 503 });
  });
});

const google = (acc: Account, body: unknown, ip = freshIp()): Promise<Response> => app.call('/v1/auth/google', { method: 'POST', headers: { ...acc.headers, 'CF-Connecting-IP': ip }, body: JSON.stringify(body) });
const walletOf = async (acc: Account): Promise<string> => (await db.prepare('SELECT wallet_id FROM devices WHERE id = ?').bind(acc.deviceId).first<{ wallet_id: string }>())!.wallet_id;

describe('POST /v1/auth/google', () => {
  it('creates the account, keeps the device\'s credits, and answers with the summary', async () => {
    const a = await account(app, 30);
    const c = claims();
    const r = await google(a, { id_token: await sign(key1, c) });
    expect(r.status).toBe(200);
    expect(await r.json()).toMatchObject({ signed_in: true, method: 'google', email: c.email, balance: 30, created: true, devices: 1 });
    const row = await db.prepare('SELECT google_sub, email, email_verified_at FROM accounts WHERE google_sub = ?').bind(c.sub).first<Json>();
    expect(row).toMatchObject({ google_sub: c.sub, email: c.email });
    expect(row!.email_verified_at).toBeGreaterThan(0);
    await expectConsistent(await walletOf(a));
  });

  it('is off until the flag is on, and says nothing about the token when it is off', async () => {
    await setConfig('flags', { google_signin_enabled: false });
    const a = await account(app);
    const r = await google(a, { id_token: 'anything' });
    expect(r.status).toBe(403);
    expect(((await r.json()) as Json).error).toBe('signin_disabled');
  });

  it('refuses a bad or missing token with 401 or 400, and creates nothing', async () => {
    const a = await account(app);
    const before = (await db.prepare('SELECT COUNT(*) AS n FROM accounts').first<{ n: number }>())!.n;
    expect((await google(a, { id_token: await sign(key1, claims({ aud: 'x' })) })).status).toBe(401);
    expect((await google(a, { id_token: 'garbage' })).status).toBe(401);
    expect((await google(a, {})).status).toBe(400);
    expect((await app.call('/v1/auth/google', { method: 'POST', body: '{}' })).status).toBe(401);
    expect((await db.prepare('SELECT COUNT(*) AS n FROM accounts').first<{ n: number }>())!.n).toBe(before);
  });

  it('the same Google identity on a second device reaches the same wallet', async () => {
    const a = await account(app, 20);
    const c = claims();
    await google(a, { id_token: await sign(key1, c) });
    const b = await account(app, 5);
    const r = (await (await google(b, { id_token: await sign(key1, c) })).json()) as Json;
    expect(r).toMatchObject({ created: false, balance: 25, devices: 2 });
    expect(await walletOf(a)).toBe(await walletOf(b));
  });

  it('Google and email sign-in with the same address reach one account and one wallet', async () => {
    const a = await account(app, 15);
    const email = `${uid().toLowerCase()}@gmail.com`;
    const emailAccount = 'acc-' + uid();
    const w = await walletOf(a);
    await db.prepare('INSERT INTO accounts(id, wallet_id, email, referral_code) VALUES(?, ?, ?, ?)').bind(emailAccount, w, email, 'EMAILACC').run();
    const b = await account(app);
    const c = claims({ email });
    const r = (await (await google(b, { id_token: await sign(key1, c) })).json()) as Json;
    expect(r).toMatchObject({ created: false, method: 'google', balance: 15 });
    const row = await db.prepare('SELECT id, google_sub FROM accounts WHERE email = ?').bind(email).first<Json>();
    expect(row).toEqual({ id: emailAccount, google_sub: c.sub });
    expect((await db.prepare('SELECT COUNT(*) AS n FROM accounts WHERE email = ?').bind(email).first<{ n: number }>())!.n).toBe(1);
  });

  it('the same Google subject with a new email is still the same account', async () => {
    const a = await account(app);
    const sub = 'stable-sub-' + uid();
    await google(a, { id_token: await sign(key1, claims({ sub, email: `old-${uid().toLowerCase()}@gmail.com` })) });
    const b = await account(app);
    const r = (await (await google(b, { id_token: await sign(key1, claims({ sub, email: `new-${uid().toLowerCase()}@gmail.com` })) })).json()) as Json;
    expect(r.created).toBe(false);
    expect((await db.prepare('SELECT COUNT(*) AS n FROM accounts WHERE google_sub = ?').bind(sub).first<{ n: number }>())!.n).toBe(1);
  });

  it('refuses an address that is already linked to a different Google identity', async () => {
    const a = await account(app);
    const email = `${uid().toLowerCase()}@gmail.com`;
    await google(a, { id_token: await sign(key1, claims({ sub: 'sub-first-' + uid(), email })) });
    const b = await account(app);
    const r = await google(b, { id_token: await sign(key1, claims({ sub: 'sub-second-' + uid(), email })) });
    expect(r.status).toBe(409);
    expect(((await r.json()) as Json).error).toBe('account_conflict');
  });

  it('takes a referral code for a new account only', async () => {
    const referrerDevice = await account(app);
    const rc = claims();
    const rr = (await (await google(referrerDevice, { id_token: await sign(key1, rc) })).json()) as Json;
    const code = rr.referral_code as string;
    const b = await account(app);
    const c = claims();
    await google(b, { id_token: await sign(key1, c), referral_code: code.toLowerCase() });
    const row = await db.prepare('SELECT a.referred_by AS by, r.id AS rid FROM accounts a JOIN accounts r ON r.referral_code = ? WHERE a.google_sub = ?').bind(code, c.sub).first<Json>();
    expect(row!.by).toBe(row!.rid);
    // an existing account signing in again with a code is not referred
    const d = await account(app);
    await google(d, { id_token: await sign(key1, rc), referral_code: code });
    expect((await db.prepare('SELECT referred_by FROM accounts WHERE google_sub = ?').bind(rc.sub).first<Json>())!.referred_by).toBeNull();
  });

  it('a device that signed in to account A and signs in to B does not move A\'s credits', async () => {
    const a = await account(app, 40);
    const first = claims();
    await google(a, { id_token: await sign(key1, first) });
    const walletA = await walletOf(a);
    await google(a, { id_token: await sign(key1, claims()) });
    expect(await walletOf(a)).not.toBe(walletA);
    expect((await walletRow(walletA)).balance).toBe(40);
    expect((await walletRow(walletA)).deleted).toBe(0);
  });

  it('limits sign-in attempts per network address like the email verify does', async () => {
    const a = await account(app);
    const ip = freshIp();
    const results: number[] = [];
    for (let i = 0; i < 11; i++) results.push((await google(a, { id_token: 'garbage' }, ip)).status);
    expect(results.slice(0, 10).every((s) => s === 401)).toBe(true);
    expect(results[10]).toBe(429);
  });

  describe('an address Google is not authoritative for', () => {
    it('creates a Google-only account with no email, and never touches an email account with that address', async () => {
      const victimEmail = `${uid().toLowerCase()}@company.test`;
      const victim = await account(app, 60);
      const victimWallet = await walletOf(victim);
      const victimAccount = 'acc-' + uid();
      await db.prepare('INSERT INTO accounts(id, wallet_id, email, email_verified_at, referral_code) VALUES(?, ?, ?, 1, ?)').bind(victimAccount, victimWallet, victimEmail, 'VICTIMAC').run();

      const attacker = await account(app);
      const sub = 'attacker-sub-' + uid();
      const r = (await (await google(attacker, { id_token: await sign(key1, claims({ sub, email: victimEmail })) })).json()) as Json;
      expect(r).toMatchObject({ signed_in: true, method: 'google', email: null, balance: 0, created: true });
      const row = await db.prepare('SELECT email, email_verified_at, wallet_id FROM accounts WHERE google_sub = ?').bind(sub).first<Json>();
      expect(row).toMatchObject({ email: null, email_verified_at: null });
      expect(row!.wallet_id).not.toBe(victimWallet);
      expect((await walletRow(victimWallet)).balance).toBe(60);
      expect((await db.prepare('SELECT google_sub FROM accounts WHERE id = ?').bind(victimAccount).first<Json>())!.google_sub).toBeNull();
    });

    it('does not claim the address either: a later email sign-in for it is a separate, clean account', async () => {
      const email = `${uid().toLowerCase()}@company.test`;
      const attacker = await account(app);
      await google(attacker, { id_token: await sign(key1, claims({ sub: 'sub-' + uid(), email })) });
      const { findOrCreateByEmail } = await import('../src/lib/accounts');
      const found = await findOrCreateByEmail(db, email);
      expect(found.created).toBe(true);
      expect(found.account.wallet_id).not.toBe(await walletOf(attacker));
    });

    it('a Workspace account (hd) is authoritative and links by email like a Gmail one', async () => {
      const email = `${uid().toLowerCase()}@company.test`;
      const a = await account(app, 15);
      const w = await walletOf(a);
      const id = 'acc-' + uid();
      await db.prepare('INSERT INTO accounts(id, wallet_id, email, referral_code) VALUES(?, ?, ?, ?)').bind(id, w, email, 'WORKSPC2').run();
      const b = await account(app);
      const r = (await (await google(b, { id_token: await sign(key1, claims({ email, hd: 'company.test' })) })).json()) as Json;
      expect(r).toMatchObject({ created: false, balance: 15 });
    });

    it('the same Google subject keeps its account', async () => {
      const sub = 'stable-' + uid();
      const a = await account(app);
      await google(a, { id_token: await sign(key1, claims({ sub, email: `${uid().toLowerCase()}@company.test` })) });
      const b = await account(app);
      expect(((await (await google(b, { id_token: await sign(key1, claims({ sub, email: `${uid().toLowerCase()}@company.test` })) })).json()) as Json).created).toBe(false);
    });
  });
});

