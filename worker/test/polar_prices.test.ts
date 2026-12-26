import { env } from 'cloudflare:workers';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../src/env';
import { addDisplayPrices, clearPolarPriceCache, pickPrice, polarProductPrice } from '../src/lib/polar_prices';
import { handleConfig, clearConfigCache } from '../src/routes/config';
import { setConfig } from './harness';

const BASE = 'https://api.polar.sh/v1';
const product = (cents: number, extra: Record<string, unknown> = {}) => ({
  id: 'x',
  prices: [{ amount_type: 'fixed', price_amount: cents, price_currency: 'usd', is_archived: false, ...extra }],
});

function stubFetch(map: Record<string, unknown>, status = 200): ReturnType<typeof vi.fn> {
  const f = vi.fn(async (url: string) => {
    const id = decodeURIComponent(String(url).split('/products/')[1] ?? '');
    return id in map ? new Response(JSON.stringify(map[id]), { status }) : new Response('{}', { status: 404 });
  });
  vi.stubGlobal('fetch', f);
  return f;
}

beforeEach(() => {
  clearPolarPriceCache();
  clearConfigCache();
});
afterEach(() => vi.unstubAllGlobals());

describe('pickPrice', () => {
  it('takes a live fixed price', () => {
    expect(pickPrice(product(499))).toEqual({ amount: 499, currency: 'usd' });
  });
  it('prefers US dollars over another currency', () => {
    const p = { prices: [{ amount_type: 'fixed', price_amount: 450, price_currency: 'EUR' }, { amount_type: 'fixed', price_amount: 499, price_currency: 'USD' }] };
    expect(pickPrice(p)).toEqual({ amount: 499, currency: 'usd' });
    expect(pickPrice({ prices: [p.prices[0]] })).toEqual({ amount: 450, currency: 'eur' });
  });
  it('skips archived, free, custom, zero, fractional and malformed prices', () => {
    expect(pickPrice(product(499, { is_archived: true }))).toBeNull();
    expect(pickPrice(product(499, { amount_type: 'free' }))).toBeNull();
    expect(pickPrice(product(499, { amount_type: 'custom' }))).toBeNull();
    expect(pickPrice(product(0))).toBeNull();
    expect(pickPrice(product(4.5))).toBeNull();
    expect(pickPrice(product(499, { price_currency: 'dollars' }))).toBeNull();
    expect(pickPrice({})).toBeNull();
    expect(pickPrice(null)).toBeNull();
    expect(pickPrice({ prices: 'x' })).toBeNull();
  });
});

describe('polarProductPrice', () => {
  it('asks Polar with the token, and remembers the answer', async () => {
    const f = stubFetch({ prod_160: product(499) });
    expect(await polarProductPrice(BASE, 'tok', 'prod_160')).toEqual({ amount: 499, currency: 'usd' });
    expect(await polarProductPrice(BASE, 'tok', 'prod_160')).toEqual({ amount: 499, currency: 'usd' });
    expect(f).toHaveBeenCalledTimes(1);
    const [url, init] = f.mock.calls[0] as [string, RequestInit];
    expect(url).toBe(`${BASE}/products/prod_160`);
    expect((init.headers as Record<string, string>).Authorization).toBe('Bearer tok');
  });
  it('asks again after ten minutes', async () => {
    const f = stubFetch({ p: product(499) });
    const t0 = 1_000_000;
    await polarProductPrice(BASE, 'tok', 'p', t0);
    await polarProductPrice(BASE, 'tok', 'p', t0 + 9 * 60_000);
    expect(f).toHaveBeenCalledTimes(1);
    await polarProductPrice(BASE, 'tok', 'p', t0 + 10 * 60_000 + 1);
    expect(f).toHaveBeenCalledTimes(2);
  });
  it('a failure gives null, and is retried after a minute, not every time', async () => {
    const f = stubFetch({});
    const t0 = 5_000_000;
    expect(await polarProductPrice(BASE, 'tok', 'missing', t0)).toBeNull();
    expect(await polarProductPrice(BASE, 'tok', 'missing', t0 + 30_000)).toBeNull();
    expect(f).toHaveBeenCalledTimes(1);
    await polarProductPrice(BASE, 'tok', 'missing', t0 + 61_000);
    expect(f).toHaveBeenCalledTimes(2);
  });
  it('a network error or unreadable answer gives null', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => { throw new Error('down'); }));
    expect(await polarProductPrice(BASE, 'tok', 'a')).toBeNull();
    vi.stubGlobal('fetch', vi.fn(async () => new Response('not json', { status: 200 })));
    expect(await polarProductPrice(BASE, 'tok', 'b')).toBeNull();
  });
});

describe('addDisplayPrices', () => {
  const packs = [{ product_id: 'a', credits: 160 }, { product_id: 'b', credits: 350 }, { product_id: 'c', credits: 750 }];

  it('adds the price to each pack that has one and leaves the others alone', async () => {
    stubFetch({ a: product(499), b: product(999) });
    const out = (await addDisplayPrices(packs, BASE, 'tok')) as Array<Record<string, unknown>>;
    expect(out[0]).toEqual({ product_id: 'a', credits: 160, display_price: { amount: 499, currency: 'usd' } });
    expect(out[1]!.display_price).toEqual({ amount: 999, currency: 'usd' });
    expect(out[2]).toEqual(packs[2]);
  });
  it('without a token or a list it returns the input as it was, and calls nobody', async () => {
    const f = stubFetch({});
    expect(await addDisplayPrices(packs, BASE, undefined)).toBe(packs);
    expect(await addDisplayPrices('nope', BASE, 'tok')).toBe('nope');
    expect(f).not.toHaveBeenCalled();
  });
  it('never changes the credits', async () => {
    stubFetch({ a: { prices: [{ amount_type: 'fixed', price_amount: 499, price_currency: 'usd' }], credits: 99999 } });
    const out = (await addDisplayPrices([packs[0]], BASE, 'tok')) as Array<Record<string, unknown>>;
    expect(out[0]!.credits).toBe(160);
  });
});

describe('GET /v1/config', () => {
  const e = (token?: string) => ({ ...(env as unknown as Env), POLAR_ACCESS_TOKEN: token ?? '' }) as Env;

  it('carries the Polar price on the web packs, and the Play packs are untouched', async () => {
    await setConfig('packs_polar', packs3());
    await setConfig('packs_play', [{ product_id: 'p25', credits: 25 }]);
    clearConfigCache();
    stubFetch({ prod_160: product(499), prod_350: product(999), prod_750: product(1999) });
    const body = (await (await handleConfig(e('tok'), 'web')).json()) as Record<string, any>;
    expect(body.packs_polar.map((p: any) => p.display_price.amount)).toEqual([499, 999, 1999]);
    expect(body.packs_polar[0].credits).toBe(160);
    expect(body.packs_play).toEqual([{ product_id: 'p25', credits: 25 }]);
  });
  it('still answers when Polar is down, with no price on the packs', async () => {
    await setConfig('packs_polar', packs3());
    clearConfigCache();
    vi.stubGlobal('fetch', vi.fn(async () => { throw new Error('down'); }));
    const body = (await (await handleConfig(e('tok'), 'web')).json()) as Record<string, any>;
    expect(body.packs_polar).toHaveLength(3);
    expect(body.packs_polar[0].display_price).toBeUndefined();
  });
  it('uses the sandbox address when config says so', async () => {
    await setConfig('packs_polar', packs3());
    await setConfig('polar_api_base', 'https://sandbox-api.polar.sh/v1');
    clearConfigCache();
    const f = stubFetch({ prod_160: product(499) });
    await handleConfig(e('tok'), 'web');
    expect((f.mock.calls[0] as [string])[0]).toContain('https://sandbox-api.polar.sh/v1/products/');
    await setConfig('polar_api_base', 'https://api.polar.sh/v1');
  });
  it('does not call Polar when there are no web packs', async () => {
    await setConfig('packs_polar', []);
    clearConfigCache();
    const f = stubFetch({});
    await handleConfig(e('tok'), 'web');
    expect(f).not.toHaveBeenCalled();
  });
});

function packs3() {
  return [{ product_id: 'prod_160', credits: 160 }, { product_id: 'prod_350', credits: 350 }, { product_id: 'prod_750', credits: 750 }];
}
