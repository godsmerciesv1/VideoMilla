import { describe, expect, it } from 'vitest';
import { account, balanceOf, JPEG_B64, makeApp, post, type App, type Account, type Json } from './harness';

const ask = (app: App, a: Account, over: Json = {}) => post(app, '/v1/assist', a, { kind: 'picture', language: 'en', project_id: 'p1', image: JPEG_B64, target_length_s: 30, ...over });
const body = async (r: Response) => (await r.json()) as Json;

describe('POST /v1/assist, kind picture', () => {
  it('writes a script from the picture; three are free, then one credit', async () => {
    const app = makeApp();
    const a = await account(app, 40);
    for (let i = 0; i < 3; i++) expect((await ask(app, a)).status).toBe(200);
    expect(await balanceOf(a.walletId)).toBe(40);
    const fourth = await body(await ask(app, a));
    expect(fourth).toMatchObject({ result: 'A small boat waits on a calm lake at dawn.', charged: 1 });
    expect(await balanceOf(a.walletId)).toBe(39);
    const sent = JSON.stringify(app.ai.calls.find((c) => c.task === 'picture')!.input);
    expect(sent).toContain('about 75 words');
  });

  it('refuses a real face and explicit pictures before anything is written or charged', async () => {
    for (const [verdict, code] of [[{ face: true, explicit: false }, 'picture_face'], [{ face: false, explicit: true }, 'picture_explicit']] as const) {
      const app = makeApp();
      app.ai.answers.vision = () => ({ choices: [{ message: { content: JSON.stringify(verdict) } }] });
      const a = await account(app, 40);
      const r = await ask(app, a);
      expect(r.status).toBe(422);
      expect((await body(r)).error).toBe(code);
      expect(app.ai.calls.some((c) => c.task === 'picture')).toBe(false);
      expect(await balanceOf(a.walletId)).toBe(40);
    }
  });

  it('charges nothing and keeps the free use when no model can write', async () => {
    const app = makeApp();
    app.ai.answers.picture = () => ({ response: 'no idea' });
    const a = await account(app, 40);
    expect((await ask(app, a)).status).toBe(503);
    app.ai.answers.picture = undefined;
    expect((await body(await ask(app, a))).free_remaining).toBe(2);
  });

  it('needs a purchase and a real picture', async () => {
    const app = makeApp();
    expect((await ask(app, await account(app, 0))).status).toBe(402);
    expect((await ask(app, await account(app, 40), { image: 'bm90IGEgcGljdHVyZSBhdCBhbGw=' })).status).toBe(400);
  });
});
