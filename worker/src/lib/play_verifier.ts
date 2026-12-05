import type { Env } from '../env';
import { cfg } from '../routes/config';
import { serviceAccountToken } from './google_tts';
import { voidPurchase } from './ledger';
import { ProviderError, providerFetch } from './provider_router';
import { voidReferral } from './referrals';
import { hashValue } from './tokens';

/**
 * Everything that talks to the Google Play Developer API (blueprint F110). Request and response shapes were
 * checked against Google's published reference (purchases.products and the Voided Purchases API). What the live
 * API really does for a licence-tester purchase, and whether consuming also acknowledges, is confirmed at gate G14.
 */
export const PLAY_SCOPE = 'https://www.googleapis.com/auth/androidpublisher';
const BASE = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications';
const DEFAULT_PACKAGE = 'com.zdmgold.videomilla';

/** The app's package id. Config key `play_package` exists only so a rename needs no release. */
export async function playPackage(db: D1Database): Promise<string> {
  const v = await cfg<unknown>(db, 'play_package');
  return typeof v === 'string' && v.length > 0 ? v : DEFAULT_PACKAGE;
}

/** The fields we use from a ProductPurchase. Google sends the millisecond times and ids as strings. */
export interface PlayPurchase {
  /** 0 purchased, 1 canceled, 2 pending. */
  purchaseState: number;
  /** 0 not consumed yet, 1 consumed. */
  consumptionState: number;
  /** 0 not acknowledged, 1 acknowledged. */
  acknowledgementState: number;
  orderId: string;
  /** 0 licence-tester purchase, 1 promo code, 2 rewarded video. Absent for an ordinary purchase. */
  purchaseType: number | null;
  quantity: number;
  productId: string | null;
}

const int = (v: unknown, fallback: number): number => (typeof v === 'number' && Number.isInteger(v) ? v : fallback);

async function authHeaders(env: Env): Promise<Record<string, string>> {
  return { Authorization: `Bearer ${await serviceAccountToken(env, PLAY_SCOPE)}`, Accept: 'application/json' };
}

/**
 * Looks a purchase up. Returns null when Google says there is no such purchase (a malformed or unknown token:
 * 400, 404 or 410), which the route treats as a refusal. Anything that is NOT about this token (no permission,
 * quota, server error, network) throws a ProviderError, so nobody is refused because Google or our setup is down.
 */
export async function getProductPurchase(env: Env, productId: string, token: string): Promise<PlayPurchase | null> {
  const pkg = await playPackage(env.DB);
  const url = `${BASE}/${encodeURIComponent(pkg)}/purchases/products/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(token)}`;
  const res = await providerFetch('play', url, { headers: await authHeaders(env) });
  if (res.status === 400 || res.status === 404 || res.status === 410) return null;
  if (!res.ok) throw new ProviderError('play', res.status, 'lookup_failed');
  const j = (await res.json().catch(() => null)) as Record<string, unknown> | null;
  if (!j || typeof j !== 'object') throw new ProviderError('play', 502, 'bad_answer');
  return {
    purchaseState: int(j.purchaseState, -1),
    consumptionState: int(j.consumptionState, 0),
    acknowledgementState: int(j.acknowledgementState, 0),
    orderId: typeof j.orderId === 'string' ? j.orderId : '',
    purchaseType: typeof j.purchaseType === 'number' ? j.purchaseType : null,
    quantity: int(j.quantity, 1),
    productId: typeof j.productId === 'string' ? j.productId : null,
  };
}

async function postAction(env: Env, productId: string, token: string, action: 'consume' | 'acknowledge'): Promise<boolean> {
  const pkg = await playPackage(env.DB);
  const url = `${BASE}/${encodeURIComponent(pkg)}/purchases/products/${encodeURIComponent(productId)}/tokens/${encodeURIComponent(token)}:${action}`;
  try {
    const res = await providerFetch('play', url, { method: 'POST', headers: { ...(await authHeaders(env)), 'Content-Type': 'application/json' }, body: '{}' });
    return res.ok;
  } catch {
    return false;
  }
}

/**
 * Consumes the purchase so the same product can be bought again. Best effort: the credits are already safe in
 * the ledger, and the app asks again at its next launch (the route handles the repeat). True when Google accepted.
 */
export const consumePurchase = (env: Env, productId: string, token: string): Promise<boolean> => postAction(env, productId, token, 'consume');

/** Acknowledges a purchase. Google refunds unacknowledged purchases after three days; whether consuming already counts is G14. */
export const acknowledgePurchase = (env: Env, productId: string, token: string): Promise<boolean> => postAction(env, productId, token, 'acknowledge');

export interface VoidedItem {
  purchaseToken: string;
  orderId: string;
  voidedTimeMillis: number;
}

export interface VoidedPage {
  items: VoidedItem[];
  next: string | null;
}

/**
 * One page of voided purchases (refunds, cancellations and charge-backs of one-time purchases). Google only
 * shows the last 30 days, oldest first, up to 1000 per page.
 */
export async function listVoided(env: Env, startMs: number, endMs: number, pageToken: string | null = null): Promise<VoidedPage> {
  const pkg = await playPackage(env.DB);
  const q = new URLSearchParams({ startTime: String(startMs), endTime: String(endMs), maxResults: '1000', type: '0' });
  if (pageToken) q.set('token', pageToken);
  const res = await providerFetch('play', `${BASE}/${encodeURIComponent(pkg)}/purchases/voidedpurchases?${q}`, { headers: await authHeaders(env) });
  if (!res.ok) throw new ProviderError('play', res.status, 'voided_failed');
  const j = (await res.json().catch(() => null)) as { voidedPurchases?: unknown; tokenPagination?: { nextPageToken?: unknown } } | null;
  if (!j) throw new ProviderError('play', 502, 'bad_answer');
  const items: VoidedItem[] = [];
  for (const v of Array.isArray(j.voidedPurchases) ? j.voidedPurchases : []) {
    const o = v as Record<string, unknown> | null;
    if (o && typeof o.purchaseToken === 'string' && o.purchaseToken.length > 0) {
      items.push({ purchaseToken: o.purchaseToken, orderId: typeof o.orderId === 'string' ? o.orderId : '', voidedTimeMillis: Number(o.voidedTimeMillis) || 0 });
    }
  }
  const next = typeof j.tokenPagination?.nextPageToken === 'string' && j.tokenPagination.nextPageToken ? j.tokenPagination.nextPageToken : null;
  return { items, next };
}

/** The keyed reference under which a Play purchase is stored: the replay guard, and the key a void is matched on. */
export const playRef = (token: string, pepper: string): Promise<string> => hashValue(`play:${token}`, pepper);

export interface VoidReport {
  checked: number;
  voided: number;
  pages: number;
}

/** A hard stop on pages per run, so no loop is unbounded (D1 and Google both have per-day limits). */
const MAX_PAGES = 20;
const WINDOW_MS = 30 * 86_400_000;

/**
 * Applies Play refunds and charge-backs: for every voided purchase in Google's 30-day window, the purchase is
 * voided once (credits removed, anything already spent becomes debt) and, inside its hold, so is its referral.
 * Safe to run any number of times: a purchase already voided, or one we never credited, changes nothing. Google
 * only keeps 30 days, so the run must happen at least that often; the daily cron does.
 */
export async function applyVoids(env: Env, nowMs: number = Date.now()): Promise<VoidReport> {
  const report: VoidReport = { checked: 0, voided: 0, pages: 0 };
  let token: string | null = null;
  do {
    const page = await listVoided(env, nowMs - WINDOW_MS, nowMs, token);
    report.pages++;
    for (const item of page.items) {
      report.checked++;
      const ref = await playRef(item.purchaseToken, env.PEPPER);
      if (await voidPurchase(env.DB, ref)) {
        report.voided++;
        await voidReferral(env.DB, ref);
      }
    }
    token = page.next;
  } while (token && report.pages < MAX_PAGES);
  return report;
}
