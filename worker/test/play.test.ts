import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../src/env';
import { runDaily } from '../src/lib/cron';
import { clearTokenCache } from '../src/lib/google_tts';
import { creditPurchase, reserve } from '../src/lib/ledger';
import { acknowledgePurchase, applyVoids, consumePurchase, getProductPurchase, listVoided, playRef } from '../src/lib/play_verifier';
import { ProviderError } from '../src/lib/provider_router';
import { account, makeAccountFor, makeApp, post, setConfig, type App, type Json } from './harness';
import { expectConsistent, newWallet, uid, walletRow } from './helpers';

const db = env.DB;
const PKG = 'com.zdmgold.videomilla';
const API = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications';

const b64 = (b: ArrayBuffer): string => {
  let s = '';
  for (const x of new Uint8Array(b)) s += String.fromCharCode(x);
  return btoa(s);
};

let saJson = '';
let app: App;

type Call = { url: string; method: string; headers: Headers; body: string };
let calls: Call[] = [];
/** Answers for the Play API, by URL. Default: every purchase is a normal, paid, unconsumed one. */
let play: (c: Call) => Response;
const purchased = (extra: Record<string, unknown> = {}): Response =>
  Response.json({ kind: 'androidpublisher#productPurchase', purchaseState: 0, consumptionState: 0, acknowledgementState: 0, orderId: 'GPA.1234-5678-9012-34567', quantity: 1, ...extra });

beforeEach(async () => {
  clearTokenCache();
  calls = [];
  play = (c) => (c.url.includes(':consume') || c.url.includes(':acknowledge') ? new Response('{}') : purchased());
  const pair = (await crypto.subtle.generateKey({ name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify'])) as CryptoKeyPair;
  // Built at run time so the file holds no key-shaped literal: this key exists only inside the test.
  const label = ['PRIVATE', 'KEY'].join(' ');
  const pem = `-----BEGIN ${label}-----\n${b64((await crypto.subtle.exportKey('pkcs8', pair.privateKey)) as ArrayBuffer).replace(/(.{64})/g, '$1\n')}\n-----END ${label}-----\n`;
  saJson = JSON.stringify({ client_email: 'svc@videomilla.iam.example', private_key: pem });
  vi.stubGlobal('fetch', async (url: string, init: RequestInit = {}) => {
    const c: Call = { url: String(url), method: init.method ?? 'GET', headers: new Headers(init.headers), body: typeof init.body === 'string' ? init.body : '' };
    if (c.url === 'https://oauth2.googleapis.com/token') return Response.json({ access_token: 'play-token', expires_in: 3600 });
    calls.push(c);
    return play(c);
  });
  app = makeApp({ GOOGLE_SA_JSON: saJson });
  await setConfig('packs_play', [{ product_id: 'com.zdmgold.videomilla.credits_90', credits: 90 }, { product_id: 'com.zdmgold.videomilla.credits_160', credits: 160 }, { product_id: 'com.zdmgold.videomilla.credits_750', credits: 750 }]);
  await setConfig('flags', { purchases_enabled: true, cartoon_me_enabled: false, google_signin_enabled: false });
  await setConfig('referral', { min_pack_credits: 90, percent: 10, hold_days: 14, max_referrals_30d: 20, max_bonus_30d: 500 });
});
afterEach(() => vi.unstubAllGlobals());

const e = (): Env => app.env;
const P160 = 'com.zdmgold.videomilla.credits_160';
const tok = (): string => 'tok-' + uid() + uid();
const signedIn = async (credits = 0) => {
  const a = await account(app, credits);
  await makeAccountFor(a.walletId);
  return a;
};
const buy = (a: Awaited<ReturnType<typeof account>>, token: string, product = P160) => post(app, '/v1/purchase/play', a, { product_id: product, purchase_token: token }, null);
const bal = async (w: string) => (await walletRow(w)).balance;

describe('looking a purchase up', () => {
  it('asks the right address with the service-account token, and reads the fields', async () => {
    play = () => purchased({ purchaseType: 0, productId: P160, consumptionState: 1, acknowledgementState: 1, quantity: 2 });
    const p = await getProductPurchase(e(), P160, 'a/b c+d');
    expect(calls[0]!.url).toBe(`${API}/${PKG}/purchases/products/${P160}/tokens/a%2Fb%20c%2Bd`);
    expect(calls[0]!.headers.get('authorization')).toBe('Bearer play-token');
    expect(p).toEqual({ purchaseState: 0, consumptionState: 1, acknowledgementState: 1, orderId: 'GPA.1234-5678-9012-34567', purchaseType: 0, quantity: 2, productId: P160 });
  });

  it('defaults the optional fields, and the package comes from config when set', async () => {
    play = () => Response.json({ purchaseState: 0 });
    const p = await getProductPurchase(e(), P160, 'tokentokentoken');
    expect(p).toMatchObject({ consumptionState: 0, acknowledgementState: 0, orderId: '', purchaseType: null, quantity: 1, productId: null });
    await setConfig('play_package', 'com.example.other');
    await getProductPurchase(e(), P160, 'tokentokentoken');
    expect(calls[1]!.url).toContain('/applications/com.example.other/');
    await db.prepare("DELETE FROM config WHERE key = 'play_package'").run();
  });

  it('a malformed or unknown token (400, 404, 410) is null; everything else is a provider error', async () => {
    for (const s of [400, 404, 410]) {
      play = () => new Response('{}', { status: s });
      expect(await getProductPurchase(e(), P160, 'tokentokentoken')).toBeNull();
    }
    play = () => new Response('{}', { status: 403 });
    const denied = await getProductPurchase(e(), P160, 'tokentokentoken').catch((x) => x);
    expect(denied).toBeInstanceOf(ProviderError);
    expect(denied.retriable).toBe(false);
    play = () => new Response('{}', { status: 503 });
    expect((await getProductPurchase(e(), P160, 'tokentokentoken').catch((x) => x)).retriable).toBe(true);
    play = () => new Response('not json');
    expect(await getProductPurchase(e(), P160, 'tokentokentoken').catch((x) => x)).toBeInstanceOf(ProviderError);
    vi.stubGlobal('fetch', async () => {
      throw new TypeError('network');
    });
    clearTokenCache();
    expect((await getProductPurchase(e(), P160, 'tokentokentoken').catch((x) => x)).retriable).toBe(true);
  });

  it('consume and acknowledge are POSTs to the :consume and :acknowledge addresses and report success', async () => {
    expect(await consumePurchase(e(), P160, 'abc')).toBe(true);
    expect(await acknowledgePurchase(e(), P160, 'abc')).toBe(true);
    expect(calls.map((c) => [c.method, c.url])).toEqual([
      ['POST', `${API}/${PKG}/purchases/products/${P160}/tokens/abc:consume`],
      ['POST', `${API}/${PKG}/purchases/products/${P160}/tokens/abc:acknowledge`],
    ]);
    play = () => new Response('{}', { status: 400 });
    expect(await consumePurchase(e(), P160, 'abc')).toBe(false);
    vi.stubGlobal('fetch', async () => {
      throw new TypeError('network');
    });
    clearTokenCache();
    expect(await consumePurchase(e(), P160, 'abc')).toBe(false);
  });
});

describe('POST /v1/purchase/play', () => {
  it('credits the pack from config, consumes the purchase, and says so', async () => {
    const a = await signedIn();
    const token = tok();
    const r = await buy(a, token);
    expect(r.status).toBe(200);
    expect(await r.json()).toMatchObject({ status: 'credited', credits: 160, consumed: true });
    expect(await bal(a.walletId)).toBe(160);
    expect(calls.filter((c) => c.url.endsWith(':consume'))).toHaveLength(1);
    const row = await db.prepare('SELECT channel, product_id, credits, order_id, state FROM purchases WHERE ref_hash = ?').bind(await playRef(token, e().PEPPER)).first();
    expect(row).toEqual({ channel: 'play', product_id: P160, credits: 160, order_id: 'GPA.1234-5678-9012-34567', state: 'paid' });
    await expectConsistent(a.walletId);
  });

  it('never trusts a credit amount from the app', async () => {
    const a = await signedIn();
    const r = await post(app, '/v1/purchase/play', a, { product_id: P160, purchase_token: tok(), credits: 999999 }, null);
    expect(((await r.json()) as Json).credits).toBe(160);
    expect(await bal(a.walletId)).toBe(160);
  });

  it('is refused while purchases are switched off, before anything else', async () => {
    await setConfig('flags', { purchases_enabled: false });
    const a = await signedIn();
    expect((await buy(a, tok())).status).toBe(403);
    expect(calls).toHaveLength(0);
  });

  it('needs a signed-in account, and Google is not asked at all without one', async () => {
    const a = await account(app);
    const r = await buy(a, tok());
    expect(r.status).toBe(401);
    expect(((await r.json()) as Json).error).toBe('sign_in_required');
    expect(calls).toHaveLength(0);
    const gone = await account(app);
    await makeAccountFor(gone.walletId, { deleted: true });
    expect((await buy(gone, tok())).status).toBe(401);
  });

  it('refuses an unknown product, a missing token and an absurd token', async () => {
    const a = await signedIn();
    expect((await buy(a, tok(), 'com.zdmgold.videomilla.credits_1')).status).toBe(400);
    expect((await post(app, '/v1/purchase/play', a, { product_id: P160 }, null)).status).toBe(400);
    expect((await buy(a, 'short')).status).toBe(400);
    expect((await buy(a, 'x'.repeat(2049))).status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it('a pending purchase credits nothing and can be asked again', async () => {
    const a = await signedIn();
    const token = tok();
    play = () => purchased({ purchaseState: 2 });
    const r = await buy(a, token);
    expect(r.status).toBe(202);
    expect(((await r.json()) as Json).status).toBe('pending');
    expect(await bal(a.walletId)).toBe(0);
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased());
    expect((await buy(a, token)).status).toBe(200);
    expect(await bal(a.walletId)).toBe(160);
  });

  it('refuses a canceled purchase, a rewarded-video one, a different product, an odd quantity and an unknown token', async () => {
    const a = await signedIn();
    const cases: Array<[string, () => Response]> = [
      ['canceled', () => purchased({ purchaseState: 1 })],
      ['unrecognized state', () => Response.json({ purchaseState: 7 })],
      ['rewarded', () => purchased({ purchaseType: 2 })],
      ['other product', () => purchased({ productId: 'com.zdmgold.videomilla.credits_750' })],
      ['quantity 0', () => purchased({ quantity: 0 })],
      ['quantity 11', () => purchased({ quantity: 11 })],
      ['unknown token', () => new Response('{}', { status: 404 })],
    ];
    for (const [name, answer] of cases) {
      play = answer;
      const r = await buy(a, tok());
      expect(r.status, name).toBe(422);
      expect(((await r.json()) as Json).error, name).toBe('invalid_purchase');
    }
    expect(await bal(a.walletId)).toBe(0);
  });

  it('a licence-tester (0) and a promo-code (1) purchase are credited', async () => {
    const a = await signedIn();
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased({ purchaseType: 0 }));
    expect((await buy(a, tok())).status).toBe(200);
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased({ purchaseType: 1 }));
    expect((await buy(a, tok())).status).toBe(200);
    expect(await bal(a.walletId)).toBe(320);
  });

  it('credits quantity times the pack', async () => {
    const a = await signedIn();
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased({ quantity: 3 }));
    expect(((await (await buy(a, tok())).json()) as Json).credits).toBe(480);
    expect(await bal(a.walletId)).toBe(480);
  });

  it('a Google outage credits nothing and the buyer can simply try again with the same token', async () => {
    const a = await signedIn();
    const token = tok();
    play = () => new Response('{}', { status: 503 });
    const r = await buy(a, token);
    expect(r.status).toBe(503);
    expect(((await r.json()) as Json).error).toBe('busy');
    play = () => new Response('{}', { status: 403 });
    const denied = await buy(a, token);
    expect(denied.status).toBe(502);
    expect(((await denied.json()) as Json).error).toBe('play_unavailable');
    expect(await bal(a.walletId)).toBe(0);
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased());
    expect((await buy(a, token)).status).toBe(200);
    expect(await bal(a.walletId)).toBe(160);
  });

  it('the same token 60 times at once is credited once', async () => {
    const a = await signedIn();
    const token = tok();
    const results = await Promise.all(Array.from({ length: 60 }, () => buy(a, token)));
    const bodies = (await Promise.all(results.map((r) => r.json()))) as Json[];
    expect(bodies.filter((b) => b.status === 'credited')).toHaveLength(1);
    expect(bodies.filter((b) => b.status === 'already_credited')).toHaveLength(59);
    expect(await bal(a.walletId)).toBe(160);
    await expectConsistent(a.walletId);
  });

  it('a replay changes nothing, and tries the consume again only if Google says it is not consumed', async () => {
    const a = await signedIn();
    const token = tok();
    expect(((await (await buy(a, token)).json()) as Json).consumed).toBe(true);
    const before = calls.filter((c) => c.url.endsWith(':consume')).length;
    play = () => purchased({ consumptionState: 1 });
    const again = (await (await buy(a, token)).json()) as Json;
    expect(again).toEqual({ status: 'already_credited', consumed: true });
    expect(calls.filter((c) => c.url.endsWith(':consume'))).toHaveLength(before);
    expect(await bal(a.walletId)).toBe(160);
  });

  it('a failed consume keeps the credit, and the repeat request finishes the consume', async () => {
    const a = await signedIn();
    const token = tok();
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}', { status: 500 }) : purchased());
    const first = (await (await buy(a, token)).json()) as Json;
    expect(first).toMatchObject({ status: 'credited', consumed: false });
    expect(await bal(a.walletId)).toBe(160);
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased());
    expect(await (await buy(a, token)).json()).toEqual({ status: 'already_credited', consumed: true });
    expect(await bal(a.walletId)).toBe(160);
  });

  it("someone else's token is not credited twice and is never consumed on their behalf", async () => {
    const owner = await signedIn();
    const thief = await signedIn();
    const token = tok();
    await buy(owner, token);
    const consumesBefore = calls.filter((c) => c.url.endsWith(':consume')).length;
    play = () => purchased();
    const r = (await (await buy(thief, token)).json()) as Json;
    expect(r.status).toBe('already_credited');
    expect(await bal(thief.walletId)).toBe(0);
    expect(await bal(owner.walletId)).toBe(160);
    expect(calls.filter((c) => c.url.endsWith(':consume'))).toHaveLength(consumesBefore);
  });

  it('pays debt first, as every purchase does', async () => {
    const a = await signedIn(100);
    await reserve(db, { key: 'req-' + uid(), walletId: a.walletId, action: 'picture', cost: 90 });
    await db.prepare('UPDATE wallets SET owed = 50 WHERE id = ?').bind(a.walletId).run();
    expect((await buy(a, tok())).status).toBe(200);
    const w = await walletRow(a.walletId);
    expect(w.owed).toBe(0);
    expect(w.balance).toBe(10 + 110);
  });

  it('grants the referral on a qualifying first purchase', async () => {
    const referrerWallet = await newWallet();
    const referrer = await makeAccountFor(referrerWallet);
    const buyer = await account(app);
    await makeAccountFor(buyer.walletId, { referredBy: referrer });
    const r = (await (await buy(buyer, tok())).json()) as Json;
    expect(r.referral).toBe('granted');
    expect(await bal(buyer.walletId)).toBe(160 + 16);
    await expectConsistent(buyer.walletId);
  });

  it('limits a wallet to 60 purchase calls an hour', async () => {
    const a = await signedIn();
    play = () => new Response('{}', { status: 404 });
    let last = 0;
    for (let i = 0; i < 61; i++) last = (await buy(a, tok())).status;
    expect(last).toBe(429);
  });

  it('refuses a missing credential', async () => {
    const r = await app.call('/v1/purchase/play', { method: 'POST', body: '{}' });
    expect(r.status).toBe(401);
  });
});

describe('the list of voided purchases', () => {
  it('asks for the last 30 days, in-app items only, and follows the page token', async () => {
    play = (c) =>
      c.url.includes('token=')
        ? Response.json({ voidedPurchases: [{ purchaseToken: 'b', orderId: 'o2', voidedTimeMillis: '2000' }] })
        : Response.json({ tokenPagination: { nextPageToken: 'p2' }, voidedPurchases: [{ purchaseToken: 'a', orderId: 'o1', voidedTimeMillis: '1000' }, { orderId: 'no token' }, 'junk'] });
    const first = await listVoided(e(), 1000, 5000);
    expect(first).toEqual({ items: [{ purchaseToken: 'a', orderId: 'o1', voidedTimeMillis: 1000 }], next: 'p2' });
    const u = new URL(calls[0]!.url);
    expect(u.pathname).toBe(`/androidpublisher/v3/applications/${PKG}/purchases/voidedpurchases`);
    expect(Object.fromEntries(u.searchParams)).toEqual({ startTime: '1000', endTime: '5000', maxResults: '1000', type: '0' });
    const second = await listVoided(e(), 1000, 5000, 'p2');
    expect(second).toEqual({ items: [{ purchaseToken: 'b', orderId: 'o2', voidedTimeMillis: 2000 }], next: null });
    expect(new URL(calls[1]!.url).searchParams.get('token')).toBe('p2');
  });

  it('an empty answer is an empty page, and an error is a provider error', async () => {
    play = () => Response.json({});
    expect(await listVoided(e(), 0, 1)).toEqual({ items: [], next: null });
    play = () => new Response('{}', { status: 403 });
    expect(await listVoided(e(), 0, 1).catch((x) => x)).toBeInstanceOf(ProviderError);
  });
});

describe('applying refunds and charge-backs', () => {
  const credited = async (credits = 160) => {
    const a = await signedIn();
    const token = tok();
    play = (c) => (c.url.endsWith(':consume') ? new Response('{}') : purchased());
    await post(app, '/v1/purchase/play', a, { product_id: credits === 160 ? P160 : 'com.zdmgold.videomilla.credits_90', purchase_token: token }, null);
    return { a, token, ref: await playRef(token, e().PEPPER) };
  };
  const voided = (...tokens: string[]) => (): Response => Response.json({ voidedPurchases: tokens.map((t) => ({ purchaseToken: t, orderId: 'o', voidedTimeMillis: '1' })) });

  it('removes the credits a refunded purchase brought, once', async () => {
    const { a, token, ref } = await credited();
    play = voided(token);
    expect(await applyVoids(e())).toEqual({ checked: 1, voided: 1, pages: 1 });
    expect(await bal(a.walletId)).toBe(0);
    expect((await db.prepare('SELECT state FROM purchases WHERE ref_hash = ?').bind(ref).first<{ state: string }>())!.state).toBe('voided');
    expect(await applyVoids(e())).toEqual({ checked: 1, voided: 0, pages: 1 });
    expect(await bal(a.walletId)).toBe(0);
    await expectConsistent(a.walletId);
  });

  it('credits already spent become debt, which blocks spending until a new purchase pays it', async () => {
    const { a, token } = await credited();
    expect(await reserve(db, { key: 'req-' + uid(), walletId: a.walletId, action: 'picture', cost: 100 })).toBe('ok');
    play = voided(token);
    await applyVoids(e());
    const w = await walletRow(a.walletId);
    expect(w.balance).toBe(0);
    expect(w.owed).toBe(100);
    expect(await reserve(db, { key: 'req-' + uid(), walletId: a.walletId, action: 'picture', cost: 1 })).toBe('debt');
    await expectConsistent(a.walletId);
  });

  it('a token we never credited, or one credited on the web, changes nothing', async () => {
    const polar = await newWallet();
    await creditPurchase(db, { refHash: 'polar-ref-' + uid(), walletId: polar, channel: 'polar', credits: 160 });
    play = voided('never-seen-' + uid());
    expect(await applyVoids(e())).toMatchObject({ checked: 1, voided: 0 });
    expect(await bal(polar)).toBe(160);
  });

  it('voids the referral bonus when the qualifying purchase is refunded inside the hold', async () => {
    const referrerWallet = await newWallet();
    const referrer = await makeAccountFor(referrerWallet);
    const buyer = await account(app);
    await makeAccountFor(buyer.walletId, { referredBy: referrer });
    const token = tok();
    await buy(buyer, token);
    expect(await bal(buyer.walletId)).toBe(176);
    play = voided(token);
    await applyVoids(e());
    const w = await walletRow(buyer.walletId);
    expect(w.balance + 0).toBe(0);
    expect((await db.prepare("SELECT state FROM referrals WHERE referred_account = (SELECT id FROM accounts WHERE wallet_id = ?)").bind(buyer.walletId).first<{ state: string }>())!.state).toBe('void');
    await expectConsistent(buyer.walletId);
  });

  it('walks every page, and stops at 20 pages even if Google never stops sending a token', async () => {
    let n = 0;
    play = () => Response.json({ tokenPagination: { nextPageToken: 'more' + n++ }, voidedPurchases: [] });
    expect((await applyVoids(e())).pages).toBe(20);
    expect(calls).toHaveLength(20);
  });

  it('a Google error is raised, so the cron records it', async () => {
    play = () => new Response('{}', { status: 500 });
    await expect(applyVoids(e())).rejects.toBeInstanceOf(ProviderError);
  });
});

describe('the daily run', () => {
  it('applies Play voids when Play is configured, and reports them', async () => {
    const a = await signedIn();
    const token = tok();
    await buy(a, token);
    play = () => Response.json({ voidedPurchases: [{ purchaseToken: token, orderId: 'o', voidedTimeMillis: '1' }] });
    const r = await runDaily(e());
    expect(r.playVoids).toEqual({ checked: 1, voided: 1, pages: 1 });
    expect(r.errors).toEqual([]);
    expect(await bal(a.walletId)).toBe(0);
  });

  it('skips the step, without an error, when no service account is configured', async () => {
    const r = await runDaily({ ...e(), GOOGLE_SA_JSON: '' } as Env);
    expect(r.playVoids).toBeNull();
    expect(r.errors).toEqual([]);
    expect(calls).toHaveLength(0);
  });

  it('a Google failure is listed in the report and does not stop the other steps or the heartbeat', async () => {
    play = () => new Response('{}', { status: 500 });
    const r = await runDaily(e());
    expect(r.errors.some((x) => x.startsWith('play_voids'))).toBe(true);
    expect(r.playVoids).toBeNull();
    const hb = await db.prepare("SELECT last_run FROM heartbeats WHERE job = 'daily'").first<{ last_run: number }>();
    expect(hb!.last_run).toBeGreaterThan(0);
  });
});
