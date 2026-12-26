import { env } from 'cloudflare:workers';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { NOT_PHOTOGRAPHIC } from '../src/lib/prompts';
import { releaseSelfPortrait, takeSelfPortrait } from '../src/lib/cartoon_me';
import { account, balanceOf, JPEG_B64, makeAccountFor, makeApp, post, setConfig, type Account, type App, type Json } from './harness';
import { uid } from './helpers';

const flags = (on: boolean) => setConfig('flags', { cartoon_me_enabled: on, google_signin_enabled: false, purchases_enabled: false });
beforeAll(() => flags(true));
afterAll(() => flags(false));

type Face = { faces: number; minor: boolean; explicit: boolean };
const answer = (f: Face) => () => ({ choices: [{ message: { content: JSON.stringify(f) } }] });
const adult: Face = { faces: 1, minor: false, explicit: false };

function appSeeing(f: Face = adult): App {
  const app = makeApp();
  app.ai.answers.vision = answer(f);
  return app;
}
async function member(app: App, attest = true): Promise<Account> {
  const a = await account(app, 40);
  await makeAccountFor(a.walletId);
  if (attest) expect((await post(app, '/v1/me/attest-adult', a, { confirm: true })).status).toBe(200);
  return a;
}
const check = (app: App, a: Account) => post(app, '/v1/reference/check', a, { image: JPEG_B64, mode: 'self' });
const portrait = (app: App, a: Account, over: Json = {}) =>
  post(app, '/v1/image', a, { style: 'comic', kind: 'portrait', visual: 'smiling, front view', project_id: 'p1', characters: [{ name: 'Me', age_band: 'adult' }], self_mode: true, references: [JPEG_B64], ...over });
const code = async (r: Response) => ((await r.json()) as Json).error;

describe('Cartoon Me', () => {
  it('is closed while the flag is off, even for an attested account', async () => {
    const app = appSeeing();
    const a = await member(app);
    await flags(false);
    for (const r of [await check(app, a), await portrait(app, a), await post(app, '/v1/me/attest-adult', a, { confirm: true })]) {
      expect(r.status).toBe(403);
      expect(await code(r)).toBe('cartoon_me_disabled');
    }
    await flags(true);
  });

  it('has its own switch for each platform', async () => {
    const app = appSeeing();
    const android = await member(app);
    await setConfig('flags', { cartoon_me_enabled: false, cartoon_me_web_enabled: true });
    expect(await code(await check(app, android))).toBe('cartoon_me_disabled');
    await env.DB.prepare("UPDATE devices SET platform = 'web' WHERE wallet_id = ?").bind(android.walletId).run();
    expect((await check(app, android)).status).toBe(200);
    await flags(true);
  });

  it('needs sign-in, then the confirmation', async () => {
    const app = appSeeing();
    const anonymous = await account(app, 10);
    expect((await post(app, '/v1/me/attest-adult', anonymous, { confirm: true })).status).toBe(401);
    expect((await portrait(app, anonymous)).status).toBe(401);
    const a = await member(app, false);
    expect(await code(await portrait(app, a))).toBe('attestation_required');
    expect(await code(await check(app, a))).toBe('attestation_required');
    expect((await post(app, '/v1/me/attest-adult', a, {})).status).toBe(400);
  });

  it('accepts one adult face and draws it in a cartoon style for one credit', async () => {
    const app = appSeeing();
    const a = await member(app);
    expect(((await (await check(app, a)).json()) as Json).ok).toBe(true);
    expect((await portrait(app, a)).status).toBe(200);
    expect(await balanceOf(a.walletId)).toBe(39);
    const sent = app.ai.calls.find((c) => c.task === 'image')!.input.form.prompt as string;
    expect(sent).toContain(NOT_PHOTOGRAPHIC);
  });

  it.each([
    [{ faces: 0, minor: false, explicit: false }, 'selfie_no_face'],
    [{ faces: 2, minor: false, explicit: false }, 'selfie_many_faces'],
    [{ faces: 1, minor: true, explicit: false }, 'selfie_minor'],
    [{ faces: 1, minor: false, explicit: true }, 'selfie_explicit'],
  ])('the picture route refuses %o and charges nothing', async (face, expected) => {
    const app = appSeeing(face);
    const a = await member(app);
    const r = await portrait(app, a);
    expect(r.status).toBe(422);
    expect(await code(r)).toBe(expected);
    expect(await balanceOf(a.walletId)).toBe(40);
    expect(app.ai.calls.some((c) => c.task === 'image')).toBe(false);
  });

  it('fails closed when either model gives no readable answer', async () => {
    const app = makeApp();
    app.ai.answers.vision = (n) => (n % 2 === 0 ? { response: 'no idea' } : answer(adult)());
    const a = await member(app);
    expect((await portrait(app, a)).status).toBe(503);
    expect(await balanceOf(a.walletId)).toBe(40);
  });

  it.each([
    [{ style: 'photoreal_story' }],
    [{ style: 'cinematic' }],
    [{ kind: 'keyframe', characters: [] }],
    [{ characters: [{ name: 'Me', age_band: 'teen' }] }],
    [{ references: [] }],
    [{ references: [JPEG_B64, JPEG_B64] }],
  ])('refuses %o', async (over) => {
    const app = appSeeing();
    const r = await portrait(app, await member(app), over);
    expect(r.status).toBe(400);
  });

  it('has no limit unless config sets one', async () => {
    const id = 'acc-' + uid();
    const results = await Promise.all(Array.from({ length: 30 }, () => takeSelfPortrait(env.DB, id)));
    expect(results.every(Boolean)).toBe(true);
  });

  it('a configured limit is atomic, and a release frees one', async () => {
    await setConfig('cartoon_me', { portraits_per_30_days: 12 });
    const id = 'acc-' + uid();
    const results = await Promise.all(Array.from({ length: 30 }, () => takeSelfPortrait(env.DB, id)));
    expect(results.filter(Boolean)).toHaveLength(12);
    await releaseSelfPortrait(env.DB, id);
    expect(await takeSelfPortrait(env.DB, id)).toBe(true);
    expect(await takeSelfPortrait(env.DB, id)).toBe(false);
  });

  it('counts the whole window, and forgets use older than 30 days', async () => {
    await setConfig('cartoon_me', { portraits_per_30_days: 12 });
    const id = 'acc-' + uid();
    const day = (n: number) => new Date(Date.now() - n * 86_400_000).toISOString().slice(0, 10);
    const put = (n: number) => env.DB.prepare('INSERT INTO counters(key, window, count) VALUES(?, ?, 12)').bind(`self:${id}:${day(n)}`, day(n)).run();
    await put(30);
    expect(await takeSelfPortrait(env.DB, id)).toBe(true);
    await put(29);
    expect(await takeSelfPortrait(env.DB, id)).toBe(false);
  });

  it('the ordinary reference check still refuses a real face', async () => {
    const app = makeApp();
    app.ai.answers.vision = () => ({ choices: [{ message: { content: '{"face":true,"explicit":false}' } }] });
    const r = await post(app, '/v1/reference/check', await member(app), { image: JPEG_B64 });
    expect(((await r.json()) as Json).reason).toBe('face');
  });
});
