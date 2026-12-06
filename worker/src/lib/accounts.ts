import { nowSeconds, randomBase64Url, randomCode } from './crypto';
import { linkWallet } from './ledger';
import { newReferralCode } from './tokens';

/**
 * Accounts (blueprint Section 52, F281): the only place accounts are created, merged, signed out or deleted.
 *
 * An account is a verified email address and/or a Google identity, tied to exactly one wallet. Devices hold a device
 * credential; signing in points that device at the account's wallet.
 *
 * Money rule (decision D-154): signing in may merge only an ANONYMOUS wallet (one with no account) into the account.
 * A device that is already signed in to account A and signs in to account B is simply re-pointed to B's wallet; A's
 * wallet is never merged, because that would move A's credits into B.
 */
export interface AccountRow {
  id: string;
  wallet_id: string;
  email: string | null;
  email_verified_at: number | null;
  google_sub: string | null;
  referral_code: string;
  referred_by: string | null;
  adult_attested_at: number | null;
  created_at: number;
  deleted: number;
}

const COLS = 'id, wallet_id, email, email_verified_at, google_sub, referral_code, referred_by, adult_attested_at, created_at, deleted';

/** Lower-cases and trims. Returns null for anything that is not a plausible address (one `@`, a dotted domain, 254 characters or fewer). */
export function normalizeEmail(input: unknown): string | null {
  if (typeof input !== 'string') return null;
  const e = input.trim().toLowerCase();
  if (e.length < 5 || e.length > 254) return null;
  const at = e.indexOf('@');
  if (at < 1 || at !== e.lastIndexOf('@')) return null;
  const domain = e.slice(at + 1);
  if (!domain.includes('.') || domain.startsWith('.') || domain.endsWith('.') || domain.includes('..')) return null;
  // No whitespace, control characters, quotes, angle brackets, commas or semicolons (header or list injection).
  if (/[\s\u0000-\u001f<>(),;:"\\]/.test(e)) return null;
  return e;
}

const isUnique = (e: unknown, what: string): boolean => String(e).includes(`UNIQUE constraint failed: ${what}`);

export async function accountByWallet(db: D1Database, walletId: string): Promise<AccountRow | null> {
  return db.prepare(`SELECT ${COLS} FROM accounts WHERE wallet_id = ? AND deleted = 0`).bind(walletId).first<AccountRow>();
}

export async function accountById(db: D1Database, id: string): Promise<AccountRow | null> {
  return db.prepare(`SELECT ${COLS} FROM accounts WHERE id = ? AND deleted = 0`).bind(id).first<AccountRow>();
}

export async function accountByEmail(db: D1Database, email: string): Promise<AccountRow | null> {
  return db.prepare(`SELECT ${COLS} FROM accounts WHERE email = ? AND deleted = 0`).bind(email).first<AccountRow>();
}

export interface Found {
  account: AccountRow;
  created: boolean;
}

/** A new account with its own new, empty wallet, in one atomic batch. A race on the same address is resolved by the caller re-reading. */
async function createAccount(db: D1Database, i: { email: string | null; googleSub: string | null; verified: boolean }, now: number): Promise<AccountRow> {
  for (let attempt = 0; attempt < 6; attempt++) {
    const walletId = randomBase64Url(16);
    const accountId = randomBase64Url(16);
    try {
      await db.batch([
        db.prepare('INSERT INTO wallets(id, support_id) VALUES(?, ?)').bind(walletId, randomCode(8)),
        db
          .prepare('INSERT INTO accounts(id, wallet_id, email, email_verified_at, google_sub, referral_code) VALUES(?, ?, ?, ?, ?, ?)')
          .bind(accountId, walletId, i.email, i.verified && i.email ? now : null, i.googleSub, newReferralCode()),
      ]);
      const row = await accountById(db, accountId);
      if (row) return row;
    } catch (e) {
      // A support-id or referral-code collision is astronomically rare: retry with new values. An email or Google id
      // collision means someone else just created it: let the caller read theirs.
      if (isUnique(e, 'accounts.email') || isUnique(e, 'accounts.google_sub')) throw e;
      if (!String(e).includes('UNIQUE')) throw e;
    }
  }
  throw new Error('could not create an account');
}

/** Finds the account for a verified email, or creates it. Two sign-ins for one new address at once end up on one account. */
export async function findOrCreateByEmail(db: D1Database, email: string, now: number = nowSeconds()): Promise<Found> {
  const existing = await accountByEmail(db, email);
  if (existing) return { account: existing, created: false };
  try {
    return { account: await createAccount(db, { email, googleSub: null, verified: true }, now), created: true };
  } catch (e) {
    if (!isUnique(e, 'accounts.email')) throw e;
    const raced = await accountByEmail(db, email);
    if (!raced) throw e;
    return { account: raced, created: false };
  }
}

export type GoogleIdentity = {
  sub: string;
  email: string;
  /**
   * True when Google is authoritative for this address (a `@gmail.com` address, or a Workspace account with an `hd`
   * claim). For any other address Google only says it verified it once; it may have changed hands since, so it is
   * never used to find or to claim an email account (decision D-165).
   */
  authoritative: boolean;
};

/**
 * Finds the account for a Google identity, or creates it. By Google subject first. Then, ONLY when Google is
 * authoritative for the address, by email, so Google and email sign-in reach the same wallet. A non-authoritative
 * identity never touches an email account, and its new account is stored WITHOUT an email, so it cannot collide with
 * (or be mistaken for) a later email sign-in for that address. Returns `conflict` when the email's account is already
 * linked to a different Google identity.
 */
export async function findOrCreateByGoogle(db: D1Database, g: GoogleIdentity, now: number = nowSeconds()): Promise<Found | 'conflict'> {
  const bySub = await db.prepare(`SELECT ${COLS} FROM accounts WHERE google_sub = ? AND deleted = 0`).bind(g.sub).first<AccountRow>();
  if (bySub) return { account: bySub, created: false };

  if (g.authoritative) {
    const byEmail = await accountByEmail(db, g.email);
    if (byEmail) {
      if (byEmail.google_sub && byEmail.google_sub !== g.sub) return 'conflict';
      await db.prepare('UPDATE accounts SET google_sub = ?, email_verified_at = COALESCE(email_verified_at, ?) WHERE id = ? AND (google_sub IS NULL OR google_sub = ?)').bind(g.sub, now, byEmail.id, g.sub).run();
      return { account: (await accountById(db, byEmail.id)) ?? byEmail, created: false };
    }
  }
  const email = g.authoritative ? g.email : null;
  try {
    return { account: await createAccount(db, { email, googleSub: g.sub, verified: g.authoritative }, now), created: true };
  } catch (e) {
    if (!isUnique(e, 'accounts.email') && !isUnique(e, 'accounts.google_sub')) throw e;
    const raced = (await db.prepare(`SELECT ${COLS} FROM accounts WHERE google_sub = ? AND deleted = 0`).bind(g.sub).first<AccountRow>()) ?? (email ? await accountByEmail(db, email) : null);
    if (!raced) throw e;
    return { account: raced, created: false };
  }
}

/** Marks the address as verified (a successful email sign-in proves it). */
export async function markEmailVerified(db: D1Database, accountId: string, now: number = nowSeconds()): Promise<void> {
  await db.prepare('UPDATE accounts SET email_verified_at = COALESCE(email_verified_at, ?) WHERE id = ?').bind(now, accountId).run();
}

interface DeviceInfo {
  wallet_id: string;
}

/** How many live devices an account's wallet already has, not counting [exceptDeviceId]. */
export async function deviceCount(db: D1Database, walletId: string, exceptDeviceId = ''): Promise<number> {
  const r = await db.prepare('SELECT COUNT(*) AS n FROM devices WHERE wallet_id = ? AND revoked = 0 AND id != ?').bind(walletId, exceptDeviceId).first<{ n: number }>();
  return r?.n ?? 0;
}

/** True when signing this device in would exceed the account's device limit. */
export async function atDeviceLimit(db: D1Database, deviceId: string, account: AccountRow, maxDevices: number): Promise<boolean> {
  const dev = await db.prepare('SELECT wallet_id FROM devices WHERE id = ? AND revoked = 0').bind(deviceId).first<DeviceInfo>();
  if (!dev) return false;
  if (dev.wallet_id === account.wallet_id) return false;
  return (await deviceCount(db, account.wallet_id, deviceId)) >= maxDevices;
}

export type MergeResult = 'ok' | 'already' | 'device_limit' | 'unknown_device';

/**
 * Points [deviceId] at the account's wallet. An anonymous wallet on the device is merged into the account's (balance,
 * debt, open requests and purchases move, one atomic batch); a wallet that belongs to another account is left alone.
 * The device limit is checked here too; a few simultaneous sign-ins can overshoot it by a device or two, which is
 * harmless (it is an abuse brake, not money).
 */
export async function mergeIntoAccount(db: D1Database, deviceId: string, account: AccountRow, maxDevices: number): Promise<MergeResult> {
  const dev = await db.prepare('SELECT wallet_id FROM devices WHERE id = ? AND revoked = 0').bind(deviceId).first<DeviceInfo>();
  if (!dev) return 'unknown_device';
  if (dev.wallet_id === account.wallet_id) return 'already';
  if ((await deviceCount(db, account.wallet_id, deviceId)) >= maxDevices) return 'device_limit';

  const owner = await accountByWallet(db, dev.wallet_id);
  if (owner) {
    await db.prepare('UPDATE devices SET wallet_id = ? WHERE id = ? AND revoked = 0').bind(account.wallet_id, deviceId).run();
    return 'ok';
  }
  const linked = await linkWallet(db, dev.wallet_id, account.wallet_id);
  if (linked === 'unknown_wallet') {
    // The device's own wallet was retired meanwhile (a concurrent sign-in moved it). Just point the device at the account.
    await db.prepare('UPDATE devices SET wallet_id = ? WHERE id = ? AND revoked = 0').bind(account.wallet_id, deviceId).run();
  }
  return 'ok';
}

/** The device gets a fresh, empty, anonymous wallet; the account and its other devices are untouched. */
export async function signOut(db: D1Database, deviceId: string): Promise<{ walletId: string; supportId: string }> {
  for (let attempt = 0; attempt < 5; attempt++) {
    const walletId = randomBase64Url(16);
    const supportId = randomCode(8);
    try {
      await db.batch([
        db.prepare('INSERT INTO wallets(id, support_id) VALUES(?, ?)').bind(walletId, supportId),
        db.prepare('UPDATE devices SET wallet_id = ? WHERE id = ? AND revoked = 0').bind(walletId, deviceId),
      ]);
      return { walletId, supportId };
    } catch (e) {
      if (!String(e).includes('UNIQUE')) throw e;
    }
  }
  throw new Error('could not sign out');
}

/**
 * Removes a wallet and its devices: credits and debt are written off in the ledger (so the books still add up), the
 * wallet is marked deleted, and every device is revoked. Purchase records stay, anonymized (they hold no personal data).
 */
function retireWalletStatements(db: D1Database, walletId: string): D1PreparedStatement[] {
  return [
    db.prepare('UPDATE devices SET revoked = 1 WHERE wallet_id = ?').bind(walletId),
    db.prepare("INSERT INTO ledger(wallet_id, delta, kind, ref) SELECT id, -balance, 'delete', NULL FROM wallets WHERE id = ? AND deleted = 0 AND balance > 0").bind(walletId),
    db.prepare('UPDATE wallets SET balance = 0, owed = 0, deleted = 1 WHERE id = ?').bind(walletId),
  ];
}

/** Deletes an account: the email and Google id are erased, the wallet is retired, every device is revoked, and the login tokens go. */
export async function deleteAccount(db: D1Database, account: AccountRow): Promise<void> {
  await db.batch([
    ...retireWalletStatements(db, account.wallet_id),
    db.prepare('UPDATE accounts SET email = NULL, google_sub = NULL, adult_attested_at = NULL, deleted = 1 WHERE id = ?').bind(account.id),
    ...(account.email ? [db.prepare('DELETE FROM auth_tokens WHERE email = ?').bind(account.email)] : []),
  ]);
}

/** Deletes an anonymous wallet's server data (a device that never signed in). */
export async function deleteAnonymousWallet(db: D1Database, walletId: string): Promise<void> {
  await db.batch(retireWalletStatements(db, walletId));
}

/** Revokes one of the account's devices. False when it is not one of this wallet's live devices. */
export async function removeDevice(db: D1Database, walletId: string, deviceId: string): Promise<boolean> {
  const r = await db.prepare('UPDATE devices SET revoked = 1 WHERE id = ? AND wallet_id = ? AND revoked = 0').bind(deviceId, walletId).run();
  return (r.meta.changes ?? 0) === 1;
}
