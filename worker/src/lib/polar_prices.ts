/**
 * Display prices for the web packs, read from Polar so Polar stays the single source of truth for what a pack costs.
 * Shape checked against Polar's products API (`GET /v1/products/{id}`): each product has `prices`, and a fixed price
 * has `amount_type: "fixed"`, `price_amount` (smallest currency unit, for example cents) and `price_currency`.
 *
 * This only decides what the app SHOWS. The credits a purchase brings still come from config, and what is charged is
 * decided by Polar at checkout. A failed or slow lookup leaves the pack without a price (the checkout page still
 * shows one), so it can never block a purchase.
 */
export interface DisplayPrice {
  /** In the smallest currency unit (cents). */
  amount: number;
  currency: string;
}

const TTL_MS = 10 * 60_000;
const FAILED_TTL_MS = 60_000;
const TIMEOUT_MS = 3000;
const cache = new Map<string, { at: number; ttl: number; value: DisplayPrice | null }>();

export function clearPolarPriceCache(): void {
  cache.clear();
}

/** Picks the price to show: the first live fixed price, in US dollars when there is one. */
export function pickPrice(product: unknown): DisplayPrice | null {
  const prices = (product as { prices?: unknown } | null)?.prices;
  if (!Array.isArray(prices)) return null;
  const fixed: DisplayPrice[] = [];
  for (const p of prices) {
    const o = p as Record<string, unknown> | null;
    if (!o || o.is_archived === true || o.amount_type !== 'fixed') continue;
    if (typeof o.price_amount !== 'number' || !Number.isInteger(o.price_amount) || o.price_amount <= 0) continue;
    if (typeof o.price_currency !== 'string' || o.price_currency.length !== 3) continue;
    fixed.push({ amount: o.price_amount, currency: o.price_currency.toLowerCase() });
  }
  return fixed.find((p) => p.currency === 'usd') ?? fixed[0] ?? null;
}

export async function polarProductPrice(base: string, token: string, productId: string, now: number = Date.now()): Promise<DisplayPrice | null> {
  const key = `${base}|${productId}`;
  const hit = cache.get(key);
  if (hit && now - hit.at < hit.ttl) return hit.value;
  let value: DisplayPrice | null = null;
  try {
    const res = await fetch(`${base}/products/${encodeURIComponent(productId)}`, {
      headers: { Authorization: `Bearer ${token}`, Accept: 'application/json' },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
    if (res.ok) value = pickPrice(await res.json().catch(() => null));
  } catch {
    value = null;
  }
  cache.set(key, { at: now, ttl: value ? TTL_MS : FAILED_TTL_MS, value });
  return value;
}

/** Adds `display_price` to each web pack that has one. Anything unexpected is returned unchanged. */
export async function addDisplayPrices(packs: unknown, base: string, token: string | undefined): Promise<unknown> {
  if (!token || !Array.isArray(packs)) return packs;
  return Promise.all(
    packs.map(async (p) => {
      const o = p as Record<string, unknown> | null;
      if (!o || typeof o.product_id !== 'string') return p;
      const price = await polarProductPrice(base, token, o.product_id);
      return price ? { ...o, display_price: price } : p;
    }),
  );
}
