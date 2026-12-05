import type { Env } from '../env';
import type { Auth } from '../lib/auth';
import { HttpError, json, readJson } from '../lib/http';
import { creditPurchase } from '../lib/ledger';
import { consumePurchase, getProductPurchase, playRef } from '../lib/play_verifier';
import { ProviderError } from '../lib/provider_router';
import { hit } from '../lib/rate_limit';
import { grantReferral } from '../lib/referrals';
import { cfg } from './config';

interface PlayPack {
  productId: string;
  credits: number;
}

/** The Android packs from config. Credits always come from here, never from anything the app or Google sends. */
export async function playPacks(db: D1Database): Promise<PlayPack[]> {
  const raw = await cfg<unknown>(db, 'packs_play');
  if (!Array.isArray(raw)) return [];
  const out: PlayPack[] = [];
  for (const p of raw) {
    const o = p as Record<string, unknown> | null;
    if (o && typeof o.product_id === 'string' && typeof o.credits === 'number' && Number.isInteger(o.credits) && o.credits > 0) {
      out.push({ productId: o.product_id, credits: o.credits });
    }
  }
  return out;
}

/** Purchase tokens are opaque; this only bounds their size so nothing absurd reaches Google or the database. */
const TOKEN_MIN = 10;
const TOKEN_MAX = 2048;
/** Consumables bought in a quantity above this are refused (the app never offers a quantity). */
const MAX_QUANTITY = 10;

/**
 * `POST /v1/purchase/play` (blueprint F111): verify a Google Play purchase and credit the wallet. Android only.
 *
 * Order matters: purchases switched on, rate limit, the pack from config, a signed-in account (before Google is
 * asked, so no quota is spent on someone who cannot buy), then Google's own answer. Then:
 *  - pending (2): nothing credited yet, the app asks again when Google says it completed;
 *  - canceled (1), a rewarded-video purchase, or an unknown token: refused;
 *  - purchased (0): `creditPurchase` once per token (a replay is `already_credited`), then the referral, then the
 *    purchase is consumed so it can be bought again. A failed consume never undoes the credit: the app repeats this
 *    request at its next launch and the repeat tries the consume again.
 * A Google outage answers 503 and credits nothing, so the buyer simply retries; the money is held by Google.
 */
export async function handlePlayPurchase(req: Request, env: Env, auth: Auth): Promise<Response> {
  const flags = (await cfg<Record<string, unknown>>(env.DB, 'flags')) ?? {};
  if (flags.purchases_enabled !== true) throw new HttpError(403, 'purchases_disabled');
  if (!(await hit(env.DB, `playbuy:${auth.walletId}`, 60, 3600)).allowed) throw new HttpError(429, 'rate_limited');

  const body = await readJson<{ product_id?: unknown; purchase_token?: unknown }>(req, 8192);
  const token = typeof body.purchase_token === 'string' ? body.purchase_token : '';
  if (token.length < TOKEN_MIN || token.length > TOKEN_MAX) throw new HttpError(400, 'invalid_token');
  const pack = (await playPacks(env.DB)).find((p) => p.productId === body.product_id);
  if (!pack) throw new HttpError(400, 'invalid_pack');

  const account = await env.DB.prepare('SELECT id FROM accounts WHERE wallet_id = ? AND deleted = 0').bind(auth.walletId).first<{ id: string }>();
  if (!account) throw new HttpError(401, 'sign_in_required');

  let purchase;
  try {
    purchase = await getProductPurchase(env, pack.productId, token);
  } catch (e) {
    if (e instanceof ProviderError) throw new HttpError(e.retriable ? 503 : 502, e.retriable ? 'busy' : 'play_unavailable');
    throw e;
  }
  if (!purchase) throw new HttpError(422, 'invalid_purchase');
  if (purchase.purchaseState === 2) return json({ status: 'pending' }, 202);
  if (purchase.purchaseState !== 0) throw new HttpError(422, 'invalid_purchase');
  // A rewarded-video "purchase" is not money. VideoMilla shows no ads, so it should never occur.
  if (purchase.purchaseType === 2) throw new HttpError(422, 'invalid_purchase');
  if (purchase.productId !== null && purchase.productId !== pack.productId) throw new HttpError(422, 'invalid_purchase');
  const quantity = purchase.quantity;
  if (quantity < 1 || quantity > MAX_QUANTITY) throw new HttpError(422, 'invalid_purchase');

  const refHash = await playRef(token, env.PEPPER);
  const credits = pack.credits * quantity;
  const outcome = await creditPurchase(env.DB, { refHash, walletId: auth.walletId, channel: 'play', credits, productId: pack.productId, orderId: purchase.orderId || undefined });

  if (outcome === 'duplicate') {
    // Already credited. Only the wallet that was credited may trigger the consume, so a stolen token does nothing.
    const owner = await env.DB.prepare('SELECT wallet_id FROM purchases WHERE ref_hash = ?').bind(refHash).first<{ wallet_id: string }>();
    let consumed = purchase.consumptionState === 1;
    if (owner?.wallet_id === auth.walletId && !consumed) consumed = await consumePurchase(env, pack.productId, token);
    return json({ status: 'already_credited', consumed });
  }
  if (outcome !== 'ok') throw new HttpError(401, 'unauthorized');

  const referral = await grantReferral(env.DB, { walletId: auth.walletId, purchaseRef: refHash, packCredits: credits });
  const consumed = await consumePurchase(env, pack.productId, token);
  return json({ status: 'credited', credits, consumed, referral });
}
