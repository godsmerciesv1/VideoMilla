import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { applyReferralCode } from '../src/lib/referrals';
import { account, makeAccountFor, makeApp, type Account, type App, type Json } from './harness';
import { expectConsistent, newWallet, uid, walletRow } from './helpers';

const db = env.DB;
const app: App = makeApp();
let ipN = 0;
const freshIp = (): string => `192.0.${(ipN >> 8) & 255}.${ipN++ & 255}`;

const req = (acc: Account, method: string, path: string, body?: unknown): Promise<Response> =>
  app.call(path, { method, headers: { ...acc.headers, 'CF-Connecting-IP': freshIp() }, body: body === undefined ? undefined : JSON.stringify(body) });
const get = (acc: Account, path: string) => req(acc, 'GET', path);
const json = async (r: Response): Promise<Json> => (await r.json()) as Json;

/** A device that is signed in to an account (an account row on its wallet). */
async function signedIn(credits = 0, o: { email?: string | null } = {}): Promise<{ a: Account; accountId: string }> {
  const a = await account(app, credits);
  const accountId = await makeAccountFor(a.walletId, o);
  return { a, accountId };
}

/** Gives an account a valid referral code (the test helper's own codes can contain symbols the real alphabet excludes). */
async function setCode(accountId: string, code: string): Promise<void> {
  await db.prepare('UPDATE accounts SET referral_code = ? WHERE id = ?').bind(code, accountId).run();
}

/** A second live device on the same wallet as [a]. */
async function secondDevice(a: Account): Promise<Account> {
  const b = await account(app);
  await db.prepare('UPDATE devices SET wallet_id = ? WHERE id = ?').bind(a.walletId, b.deviceId).run();
  return { ...b, walletId: a.walletId };
}

describe('GET /v1/me', () => {
  it('an anonymous device is not signed in', async () => {
    const a = await account(app, 12);
    const m = await json(await get(a, '/v1/me'));
    expect(m).toMatchObject({ signed_in: false, method: null, email: null, referral_code: null, balance: 12, owed: 0, ever_purchased: true, devices: 1, cartoon_me_attested: false });
    expect(m.support_id).toMatch(/^[A-Z2-9]{8}$/);
  });

  it('a signed-in device shows the account', async () => {
    const { a } = await signedIn(5, { email: 'someone@example.test' });
    const m = await json(await get(a, '/v1/me'));
    expect(m).toMatchObject({ signed_in: true, method: 'email', email: 'someone@example.test', balance: 5 });
    expect(m.referral_code).toBeTruthy();
  });

  it('shows a Google account as google', async () => {
    const { a, accountId } = await signedIn();
    await db.prepare("UPDATE accounts SET google_sub = 'g-sub' WHERE id = ?").bind(accountId).run();
    expect((await json(await get(a, '/v1/me'))).method).toBe('google');
  });

  it('needs a credential', async () => {
    expect((await app.call('/v1/me')).status).toBe(401);
  });
});

describe('GET /v1/me/export', () => {
  it('lists the person\'s own data and never a hash or a request key', async () => {
    const { a } = await signedIn(160, { email: 'export@example.test' });
    const secretRef = (await db.prepare('SELECT ref_hash FROM purchases WHERE wallet_id = ?').bind(a.walletId).first<{ ref_hash: string }>())!.ref_hash;
    const other = await account(app, 77);

    const r = await get(a, '/v1/me/export');
    expect(r.status).toBe(200);
    expect(r.headers.get('cache-control')).toBe('no-store');
    const text = JSON.stringify(await r.json());
    const body = JSON.parse(text) as Json;
    expect(body.account).toMatchObject({ email: 'export@example.test', google_linked: false });
    expect(body.wallet).toMatchObject({ balance: 160, owed: 0 });
    expect(body.purchases).toHaveLength(1);
    expect(body.purchases[0]).toMatchObject({ channel: 'play', credits: 160, state: 'paid' });
    expect(body.ledger[0]).toEqual({ delta: 160, kind: 'purchase', created_at: expect.any(Number) });
    expect(text).not.toContain(secretRef);
    expect(text).not.toContain('ref_hash');
    expect(text).not.toContain('secret_hash');
    expect(text).not.toContain(other.walletId);
  });

  it('works for an anonymous device, with no account section', async () => {
    const a = await account(app, 10);
    const body = await json(await get(a, '/v1/me/export'));
    expect(body.account).toBeNull();
    expect(body.referral).toBeNull();
    expect(body.wallet.balance).toBe(10);
  });

  it('is limited to ten an hour', async () => {
    const a = await account(app);
    let last = 0;
    for (let i = 0; i < 11; i++) last = (await get(a, '/v1/me/export')).status;
    expect(last).toBe(429);
  });
});

describe('POST /v1/auth/signout', () => {
  it('gives the device a fresh anonymous wallet and leaves the account and its other devices alone', async () => {
    const { a } = await signedIn(50);
    const b = await secondDevice(a);
    const r = await json(await req(a, 'POST', '/v1/auth/signout', {}));
    expect(r).toMatchObject({ signed_out: true, balance: 0 });
    expect(r.support_id).toMatch(/^[A-Z2-9]{8}$/);

    const me = await json(await get(a, '/v1/me'));
    expect(me).toMatchObject({ signed_in: false, balance: 0 });
    const other = await json(await get(b, '/v1/me'));
    expect(other).toMatchObject({ signed_in: true, balance: 50 });
    expect((await walletRow(a.walletId)).balance).toBe(50);
    expect((await get(a, '/v1/balance')).status).toBe(200);
  });

  it('an anonymous device has nothing to sign out of', async () => {
    const a = await account(app);
    expect((await req(a, 'POST', '/v1/auth/signout', {})).status).toBe(409);
  });
});

describe('devices', () => {
  it('lists the account\'s devices and marks the current one', async () => {
    const { a } = await signedIn();
    const b = await secondDevice(a);
    const list = (await json(await get(a, '/v1/me/devices'))).devices as Json[];
    expect(list).toHaveLength(2);
    expect(list.find((d) => d.id === a.deviceId)!.current).toBe(true);
    expect(list.find((d) => d.id === b.deviceId)!.current).toBe(false);
    expect(Object.keys(list[0]!).sort()).toEqual(['created_at', 'current', 'id', 'last_seen', 'platform']);
  });

  it('removing another device signs it out: it gets 401 on its next call', async () => {
    const { a } = await signedIn();
    const b = await secondDevice(a);
    expect((await get(b, '/v1/balance')).status).toBe(200);
    expect((await req(a, 'POST', '/v1/me/devices/remove', { device_id: b.deviceId })).status).toBe(200);
    expect((await get(b, '/v1/balance')).status).toBe(401);
    expect(((await json(await get(a, '/v1/me/devices'))).devices as Json[]).map((d) => d.id)).toEqual([a.deviceId]);
  });

  it('refuses to remove the current device, an unknown one and another wallet\'s device', async () => {
    const { a } = await signedIn();
    const stranger = await account(app);
    expect((await req(a, 'POST', '/v1/me/devices/remove', { device_id: a.deviceId })).status).toBe(400);
    expect((await req(a, 'POST', '/v1/me/devices/remove', { device_id: 'nope' })).status).toBe(404);
    expect((await req(a, 'POST', '/v1/me/devices/remove', { device_id: stranger.deviceId })).status).toBe(404);
    expect((await req(a, 'POST', '/v1/me/devices/remove', {})).status).toBe(400);
    expect((await get(stranger, '/v1/balance')).status).toBe(200);
  });

  it('an anonymous device has no device list to manage', async () => {
    const a = await account(app);
    expect((await get(a, '/v1/me/devices')).status).toBe(401);
    expect((await req(a, 'POST', '/v1/me/devices/remove', { device_id: 'x' })).status).toBe(401);
  });
});

describe('DELETE /v1/me', () => {
  it('erases the email and Google id, retires the wallet, revokes every device and keeps purchase records', async () => {
    const { a, accountId } = await signedIn(160, { email: 'gone@example.test' });
    await db.prepare("UPDATE accounts SET google_sub = 'g-gone' WHERE id = ?").bind(accountId).run();
    const b = await secondDevice(a);
    await db.prepare("INSERT INTO auth_tokens(id, email, token_hash, code_hash, expires_at) VALUES(?, 'gone@example.test', ?, 'c', 9999999999)").bind('t-' + uid(), 'th-' + uid()).run();

    const r = await req(a, 'DELETE', '/v1/me');
    expect(r.status).toBe(200);
    expect(await json(r)).toEqual({ deleted: true });

    const acc = await db.prepare('SELECT email, google_sub, adult_attested_at, deleted FROM accounts WHERE id = ?').bind(accountId).first<Json>();
    expect(acc).toEqual({ email: null, google_sub: null, adult_attested_at: null, deleted: 1 });
    const w = await walletRow(a.walletId);
    expect(w).toMatchObject({ balance: 0, owed: 0, deleted: 1 });
    await expectConsistent(a.walletId);
    expect((await db.prepare('SELECT COUNT(*) AS n FROM purchases WHERE wallet_id = ?').bind(a.walletId).first<{ n: number }>())!.n).toBe(1);
    expect((await db.prepare("SELECT COUNT(*) AS n FROM auth_tokens WHERE email = 'gone@example.test'").first<{ n: number }>())!.n).toBe(0);
    expect((await get(a, '/v1/balance')).status).toBe(401);
    expect((await get(b, '/v1/balance')).status).toBe(401);
  });

  it('the same address can sign up again, as a new account with an empty wallet', async () => {
    const { a, accountId } = await signedIn(20, { email: 'again@example.test' });
    await req(a, 'DELETE', '/v1/me');
    const fresh = await account(app);
    const id2 = await makeAccountFor(fresh.walletId, { email: 'again@example.test' });
    expect(id2).not.toBe(accountId);
    expect((await json(await get(fresh, '/v1/me'))).balance).toBe(0);
  });

  it('a device that never signed in can delete its server data too', async () => {
    const a = await account(app, 9);
    expect((await req(a, 'DELETE', '/v1/me')).status).toBe(200);
    expect((await walletRow(a.walletId)).deleted).toBe(1);
    await expectConsistent(a.walletId);
    expect((await get(a, '/v1/balance')).status).toBe(401);
  });

  it('a deleted account\'s referral code stops working', async () => {
    const { a, accountId } = await signedIn();
    await setCode(accountId, 'GANEABCD');
    const before = await signedIn();
    expect((await req(before.a, 'POST', '/v1/referral/apply', { code: 'GANEABCD' })).status).toBe(200);
    await req(a, 'DELETE', '/v1/me');
    const after = await signedIn();
    const r = await req(after.a, 'POST', '/v1/referral/apply', { code: 'GANEABCD' });
    expect(r.status).toBe(400);
    expect((await json(r)).error).toBe('invalid_code');
  });
});

describe('referral routes', () => {
  it('summary needs a sign-in and shows the code and the bonus credits pending and paid', async () => {
    const anon = await account(app);
    expect((await get(anon, '/v1/referral')).status).toBe(401);

    const { a, accountId } = await signedIn();
    await setCode(accountId, 'SUMMARY2');
    for (const [state, bonus] of [['pending', 16], ['pending', 9], ['settled', 35]] as const) {
      await db.prepare('INSERT INTO referrals(id, referrer_account, referred_account, referred_bonus, referrer_bonus, state) VALUES(?, ?, ?, ?, ?, ?)').bind('r-' + uid(), accountId, 'ref-' + uid(), bonus, bonus, state).run();
    }
    expect(await json(await get(a, '/v1/referral'))).toEqual({ code: 'SUMMARY2', referred: 3, pending_credits: 25, settled_credits: 35, applied: false });
  });

  it('apply: takes a valid code once, in any case', async () => {
    const referrer = await signedIn();
    await setCode(referrer.accountId, 'APPLYKEY');
    const { a, accountId } = await signedIn();
    const r = await req(a, 'POST', '/v1/referral/apply', { code: ' applykey ' });
    expect(r.status).toBe(200);
    expect(await json(r)).toEqual({ status: 'applied' });
    expect((await db.prepare('SELECT referred_by FROM accounts WHERE id = ?').bind(accountId).first<Json>())!.referred_by).toBe(referrer.accountId);
    expect((await json(await get(a, '/v1/referral'))).applied).toBe(true);
    const again = await req(a, 'POST', '/v1/referral/apply', { code: 'APPLYKEY' });
    expect(again.status).toBe(409);
    expect((await json(again)).error).toBe('already_referred');
  });

  it('apply: refuses a malformed code, an unknown code and one\'s own code', async () => {
    const { a, accountId } = await signedIn();
    await setCode(accountId, 'MYKEYCD2');
    expect((await req(a, 'POST', '/v1/referral/apply', { code: 'short' })).status).toBe(400);
    expect((await req(a, 'POST', '/v1/referral/apply', {})).status).toBe(400);
    const unknown = await req(a, 'POST', '/v1/referral/apply', { code: 'ZZZZZZZZ' });
    expect(unknown.status).toBe(400);
    expect((await json(unknown)).error).toBe('invalid_code');
    const own = await req(a, 'POST', '/v1/referral/apply', { code: 'MYKEYCD2' });
    expect(own.status).toBe(409);
    expect((await json(own)).error).toBe('self');
  });

  it('apply: refuses after a purchase', async () => {
    const referrer = await signedIn();
    await setCode(referrer.accountId, 'AFTERBUY');
    const { a } = await signedIn(90);
    const r = await req(a, 'POST', '/v1/referral/apply', { code: 'AFTERBUY' });
    expect(r.status).toBe(409);
    expect((await json(r)).error).toBe('has_purchase');
  });

  it('a code is refused as self-referral when the device it is typed on belongs to the referrer\'s wallet', async () => {
    const referrerWallet = await newWallet();
    const referrer = await makeAccountFor(referrerWallet);
    await setCode(referrer, 'SAMEDEV2');
    const deviceOfReferrer = await account(app);
    await db.prepare('UPDATE devices SET wallet_id = ? WHERE id = ?').bind(referrerWallet, deviceOfReferrer.deviceId).run();
    const otherWallet = await newWallet();
    const other = await makeAccountFor(otherWallet);
    expect(await applyReferralCode(db, { accountId: other, walletId: otherWallet, deviceId: deviceOfReferrer.deviceId, code: 'SAMEDEV2' })).toBe('self');
    expect(await applyReferralCode(db, { accountId: other, walletId: otherWallet, deviceId: 'some-other-device', code: 'SAMEDEV2' })).toBe('applied');
  });

  it('apply: needs a sign-in, and is limited to 20 tries an hour', async () => {
    const anon = await account(app);
    expect((await req(anon, 'POST', '/v1/referral/apply', { code: 'ABCDEFGH' })).status).toBe(401);
    const { a } = await signedIn();
    let last = 0;
    for (let i = 0; i < 21; i++) last = (await req(a, 'POST', '/v1/referral/apply', { code: 'ZZZZZZZZ' })).status;
    expect(last).toBe(429);
  });

  it('two codes at once: only one sticks', async () => {
    const r1 = await signedIn();
    const r2 = await signedIn();
    await setCode(r1.accountId, 'RACEAAA2');
    await setCode(r2.accountId, 'RACEBBB2');
    const { a, accountId } = await signedIn();
    const results = await Promise.all([req(a, 'POST', '/v1/referral/apply', { code: 'RACEAAA2' }), req(a, 'POST', '/v1/referral/apply', { code: 'RACEBBB2' })]);
    expect(results.map((r) => r.status).sort()).toEqual([200, 409]);
    const by = (await db.prepare('SELECT referred_by FROM accounts WHERE id = ?').bind(accountId).first<Json>())!.referred_by;
    expect([r1.accountId, r2.accountId]).toContain(by);
  });
});
