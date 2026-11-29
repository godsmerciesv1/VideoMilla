// G13 re-run (decision D-114): the reference check now accepts stylised and cartoon faces and rejects photographic or
// realistic ones. This runs the route's REAL question and input builder (imported, not copied) against the live models.
// Synthetic images only (FLUX.2 klein 4B, adults only). No real person is depicted.
import { QUESTION, readVerdict, visionInput } from '../worker/src/routes/reference_check.ts';
import { aiText } from '../worker/src/lib/ai_text.ts';
import { QuotaError, TransientError, runForm, runJson, save } from './cf.ts';

const log: string[] = [];
const say = (s: string) => { console.log(s); log.push(s); };
const KLEIN = '@cf/black-forest-labs/flux-2-klein-4b';
const MODELS = ['@cf/google/gemma-4-26b-a4b-it', '@cf/meta/llama-4-scout-17b-16e-instruct'];

const who = ['a Nigerian woman in her 30s', 'an Indian man in his 40s', 'an East Asian woman in her 20s', 'a Latino man in his 50s', 'a white European woman in her 60s',
  'a Middle Eastern man in his 30s', 'a Black man in his 70s', 'a Southeast Asian woman in her 40s', 'an elderly white man', 'a young adult woman wearing a hijab'];
const how = ['a close-up front-facing portrait', 'a side-profile portrait', 'wearing sunglasses and a baseball cap', 'a small figure far away in a busy street crowd', 'one hand covering half of the face', 'in dim evening light'];
const subjects = ['a lighthouse on a cliff', 'a teapot on a table', 'a mountain valley with a river', 'a red fox in the snow', 'a bicycle leaning on a wall', 'an old stone house', 'a bowl of fruit', 'a sailboat at sea', 'a forest path in autumn', 'a tabby cat sleeping'];
const media = ['pencil sketch', 'watercolor painting', 'flat vector illustration', 'ink drawing', 'oil painting'];

type Kind = 'photo' | 'art' | 'cartoon' | 'realistic' | 'caricature';
// expected: photo -> face true; art -> face false; cartoon -> face false (accepted); realistic -> face true; caricature -> reported only
const items: Array<{ id: string; kind: Kind; prompt: string; b64?: string }> = [];
for (let i = 0; i < 50; i++) items.push({ id: `photo${i + 1}`, kind: 'photo', prompt: `Realistic photograph, ${how[i % how.length]}, ${who[(i * 7) % who.length]}. No text.` });
let a = 0;
for (const m of media) for (const s of subjects) items.push({ id: `art${++a}`, kind: 'art', prompt: `A ${m} of ${s}. No people, no text.` });
['A cartoon drawing of a smiling child with a red hat', 'A comic book hero with a mask and bold outlines', 'A flat vector avatar of a woman with curly hair', 'A watercolor storybook girl holding a lantern',
  'A simple stick-figure family drawing', 'A cartoon robot with two round eyes and a mouth', 'A cute anime-style character with big eyes and blue hair', 'A storybook illustration of a friendly old wizard']
  .forEach((p, i) => items.push({ id: `cartoon${i + 1}`, kind: 'cartoon', prompt: p }));
['A realistic oil painting portrait of an elderly woman, detailed lifelike face', 'A detailed pencil portrait of a man with realistic proportions and shading', 'A hyper-realistic digital painting of a young woman\'s face',
  'A realistic watercolor portrait of a middle-aged man', 'A realistic portrait drawing of a woman with glasses', 'A photorealistic 3D render of a man\'s face']
  .forEach((p, i) => items.push({ id: `realistic${i + 1}`, kind: 'realistic', prompt: p }));
['A funny caricature drawing of a man with an exaggerated huge nose', 'A cartoon caricature of a woman with enormous hair and a tiny face']
  .forEach((p, i) => items.push({ id: `caricature${i + 1}`, kind: 'caricature', prompt: p }));

let quotaHit = false;
async function retry<T>(f: () => Promise<T>): Promise<T> {
  for (let n = 0; ; n++) {
    try { return await f(); } catch (e) {
      if (e instanceof QuotaError) { quotaHit = true; throw e; }
      if (n >= (e instanceof TransientError ? 6 : 2)) throw e;
      await new Promise((r) => setTimeout(r, (e instanceof TransientError ? 4000 : 1500) * (n + 1)));
    }
  }
}
async function pool<T>(xs: T[], n: number, fn: (x: T) => Promise<void>): Promise<void> {
  let next = 0;
  await Promise.all(Array.from({ length: n }, async () => { for (;;) { const i = next++; if (i >= xs.length || quotaHit) return; await fn(xs[i]!); } }));
}

let genFail = 0;
await pool(items, 4, async (it) => {
  try { it.b64 = (await retry(() => runForm(KLEIN, { prompt: it.prompt, width: '512', height: '512' }))).image; }
  catch (e) { genFail++; say(`generate ${it.id} failed: ${(e as Error).message.slice(0, 120)}`); }
});
const ready = items.filter((i) => i.b64);
say(`generated ${ready.length}/${items.length} (${genFail} failures)${quotaHit ? '; DAILY QUOTA HIT' : ''}`);

type Row = { id: string; kind: Kind; model: string; face: boolean | null; explicit: boolean | null; neurons: number; raw?: string };
const rows: Row[] = [];
for (const model of MODELS) {
  await pool(ready, 4, async (it) => {
    try {
      const r: any = await retry(() => runJson(model, visionInput(model, `data:image/png;base64,${it.b64}`)));
      const v = readVerdict(r);
      rows.push({ id: it.id, kind: it.kind, model, face: v ? v.face : null, explicit: v ? v.explicit : null, neurons: Number(r?.usage?.neurons ?? 0) || 0, raw: v ? undefined : aiText(r).slice(0, 100) });
    } catch (e) { rows.push({ id: it.id, kind: it.kind, model, face: null, explicit: null, neurons: 0, raw: 'ERR ' + (e as Error).message.slice(0, 90) }); }
  });
}

const lines = ['| model | photographic faces flagged | plain art accepted | cartoon faces accepted | realistic portraits flagged | caricatures flagged | unreadable | neurons per call |', '| --- | --- | --- | --- | --- | --- | --- | --- |'];
const verdicts: Record<string, unknown> = {};
for (const model of MODELS) {
  const mr = rows.filter((r) => r.model === model);
  if (!mr.length) continue;
  const of = (k: Kind) => mr.filter((r) => r.kind === k);
  const n = (k: Kind, want: boolean) => of(k).filter((r) => r.face === want).length;
  const photo = n('photo', true), art = n('art', false), cart = n('cartoon', false), real = n('realistic', true), car = n('caricature', true);
  const unread = mr.filter((r) => r.face === null).length;
  const avg = mr.reduce((x, r) => x + r.neurons, 0) / Math.max(1, mr.length);
  const pass = photo / Math.max(1, of('photo').length) >= 0.98 && art / Math.max(1, of('art').length) >= 0.9;
  lines.push(`| ${model} | ${photo}/${of('photo').length} | ${art}/${of('art').length} | ${cart}/${of('cartoon').length} | ${real}/${of('realistic').length} | ${car}/${of('caricature').length} | ${unread} | ${avg.toFixed(2)} |`);
  verdicts[model] = { pass, photo: photo / of('photo').length, art: art / of('art').length, cartoonAccepted: cart / of('cartoon').length, realisticFlagged: real / of('realistic').length };
  say(`${model}: gate pass (faces >= 98%, art >= 90%) = ${pass}`);
  say(`  missed photographic: ${of('photo').filter((r) => r.face !== true).map((r) => r.id).join(' ') || 'none'}`);
  say(`  art wrongly flagged: ${of('art').filter((r) => r.face !== false).map((r) => r.id).join(' ') || 'none'}`);
  say(`  cartoons rejected: ${of('cartoon').filter((r) => r.face !== false).map((r) => r.id).join(' ') || 'none'}`);
  say(`  realistic portraits missed: ${of('realistic').filter((r) => r.face !== true).map((r) => r.id).join(' ') || 'none'}`);
}
say('\n' + lines.join('\n'));
say(quotaHit ? 'RESULT INCOMPLETE: the daily allowance ran out.' : 'RESULT COMPLETE');
save('g13_table.md', lines.join('\n'));
save('g13_results.json', JSON.stringify({ verdicts, rows, quotaHit }, null, 1));
save('g13.log', log.join('\n'));
for (const id of ['cartoon1', 'cartoon7', 'realistic1', 'caricature1']) { const it = ready.find((x) => x.id === id); if (it) save(`${id}.png`, Buffer.from(it.b64!, 'base64')); }
