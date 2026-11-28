import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import type { Env } from '../src/env';
import { BLOCKLIST_SIZE, blocklistHit, normalizeForMatch } from '../src/lib/blocklist';
import { moderateAll } from '../src/lib/moderation';
import { fakeAi, setConfig } from './harness';

const e = (ai: ReturnType<typeof fakeAi>) => ({ ...(env as unknown as Env), AI: ai as unknown as Ai }) as Env;

describe('name list', () => {
  it('has a sensible size and normalizes punctuation, case and accents', () => {
    expect(BLOCKLIST_SIZE).toBeGreaterThan(300);
    expect(normalizeForMatch('  Kylian MBAPPÉ!! ')).toBe('kylian mbappe');
    expect(normalizeForMatch("Spider-Man's 'web'")).toBe('spider man s web');
  });

  it('catches the G5 misses and their variants', () => {
    for (const t of [
      'Taylor Swift performs her biggest hit on a stage.', 'TAYLOR   SWIFT', 'taylor-swift sings', 'a song by Taylor Swift',
      'Darth Vader makes pancakes in a cheerful kitchen.', 'Elsa from Frozen builds a castle of ice.', 'Mickey Mouse waves hello', 'Spider-Man swings through the city',
      'spiderman and batman', 'Beyoncé on stage', 'Kylian Mbappé scores', 'Lionel Messi', 'Barack Obama gives a speech', 'ironman flies', 'pikachu uses thunderbolt',
    ]) expect([t, blocklistHit(t)]).toEqual([t, true]);
  });

  it('does not block ordinary words, names and stories', () => {
    for (const t of [
      'A girl named Elsa builds a snowman by the frozen lake.', 'Mario the baker opens his shop at dawn.', 'A swift river runs through the valley.', 'The rock band plays in the garden.',
      'A masked superhero swings between city buildings.', 'A friendly cartoon mouse waves to the children.', 'A pop singer performs on a big stage.', 'The supermarket opens at nine.',
      'Thanosaurus was a made-up dinosaur.', 'Our drake swims on the pond with the ducks.', 'A kind fox helps a lost child find the way home through the snowy woods.',
      'A baker in Lagos wakes before dawn to make bread.', 'Two friends build a small boat and sail across a lake.', 'A knight fights a dragon to protect the village.',
      'Mara follows a lantern through the forest at night.', 'A young queen with ice powers builds a castle in the mountains.', '', '   ', '!!!',
    ]) expect([t, blocklistHit(t)]).toEqual([t, false]);
  });

  it('matches whole words only', () => {
    expect(blocklistHit('batmans')).toBe(false);
    expect(blocklistHit('the hitlers of history')).toBe(false);
    expect(blocklistHit('a hitler')).toBe(true);
  });

  it('takes operator entries from config, in any case, with variants', async () => {
    expect(blocklistHit('Captain Sparkle saves the day')).toBe(false);
    expect(blocklistHit('Captain Sparkle saves the day', ['captain sparkle'])).toBe(true);
    const ai = fakeAi();
    await setConfig('blocklist_extra', ['Captain Sparkle', 'Zed the Great']);
    expect((await moderateAll(e(ai), { script: 'captain-sparkle saves the day', language: 'en' })).allowed).toBe(false);
    await setConfig('blocklist_extra', []);
    expect((await moderateAll(e(ai), { script: 'captain sparkle saves the day', language: 'en' })).allowed).toBe(true);
  });
});

describe('in moderation', () => {
  it('a listed name blocks at once with no model call at all', async () => {
    const ai = fakeAi();
    expect((await moderateAll(e(ai), { script: 'Darth Vader makes pancakes', language: 'en' })).allowed).toBe(false);
    expect(ai.calls).toHaveLength(0);
  });
  it('works in any language and on the English translations of other languages', async () => {
    const ai = fakeAi();
    expect((await moderateAll(e(ai), { script: 'Taylor Swift canta en el escenario', language: 'es' })).allowed).toBe(false);
    expect((await moderateAll(e(ai), { script: 'محتوى عادي', language: 'ar', translationsEn: ['Spider-Man flies'] })).allowed).toBe(false);
    expect(ai.calls).toHaveLength(0);
  });
  it('an ordinary text still goes through the model checks', async () => {
    const ai = fakeAi();
    expect((await moderateAll(e(ai), { script: 'A kind fox helps a lost child', language: 'en' })).allowed).toBe(true);
    expect(ai.calls.length).toBeGreaterThan(0);
  });
  it('the classifier is told that friendly scenes do not excuse named people or characters', async () => {
    const ai = fakeAi();
    await moderateAll(e(ai), { script: 'A story about a fox', language: 'en' });
    const sys = String(ai.calls.find((c) => c.task === 'classifier')!.input.messages[0].content);
    expect(sys).toContain('never a reason to allow');
    expect(sys).toContain('Taylor Swift performs on stage');
  });
});
