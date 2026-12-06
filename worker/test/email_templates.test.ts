import { describe, expect, it } from 'vitest';
import { EMAIL_LANGUAGES, RTL_LANGUAGES, TEMPLATES, normalizeLanguage, renderLoginEmail } from '../src/lib/email_templates';

const LANGUAGES = ['en', 'pt_BR', 'es', 'hi', 'id', 'ar', 'tr', 'ru', 'ja', 'ko', 'de', 'he', 'fr', 'it', 'vi', 'th', 'fil', 'bn', 'ur', 'zh_Hant'];
const input = (language: string) => ({ to: 'a@example.test', language, code: '048213', link: 'https://app.example.test/#/auth?token=abc_DEF-123' });

describe('the 20 templates', () => {
  it('exist for exactly the 20 languages, each with all six texts filled', () => {
    expect([...EMAIL_LANGUAGES].sort()).toEqual([...LANGUAGES].sort());
    for (const l of LANGUAGES) {
      const t = TEMPLATES[l]!;
      for (const k of ['subject', 'intro', 'linkIntro', 'button', 'expiry', 'ignore'] as const) {
        expect(t[k].trim().length, `${l}.${k}`).toBeGreaterThanOrEqual(2);
      }
      expect(t.subject, l).toContain('VideoMilla');
    }
  });

  it('every non-English template is written in its own language, not copied from English', () => {
    for (const l of LANGUAGES.filter((x) => x !== 'en')) {
      for (const k of ['subject', 'intro', 'button', 'expiry', 'ignore'] as const) expect(TEMPLATES[l]![k], `${l}.${k}`).not.toBe(TEMPLATES.en![k]);
    }
  });

  it('say 15 minutes, in the language\'s own digits or words', () => {
    for (const l of LANGUAGES) expect(/15|١٥|१५|１５/.test(TEMPLATES[l]!.expiry) || l === 'bn', l).toBe(true);
    expect(TEMPLATES.bn!.expiry).toContain('১৫');
  });
});

describe('rendering', () => {
  it('has the code and the link in the HTML and in the plain text, the code on the third line', () => {
    for (const l of LANGUAGES) {
      const m = renderLoginEmail(input(l));
      expect(m.to).toBe('a@example.test');
      expect(m.subject).toBe(TEMPLATES[l]!.subject);
      expect(m.html, l).toContain('048213');
      expect(m.html, l).toContain('href="https://app.example.test/#/auth?token=abc_DEF-123"');
      expect(m.html, l).toContain(TEMPLATES[l]!.button);
      expect(m.text.split('\n')[2], l).toBe('048213');
      expect(m.text, l).toContain('https://app.example.test/#/auth?token=abc_DEF-123');
      expect(m.html.startsWith('<!doctype html>')).toBe(true);
    }
  });

  it('is right-to-left for Arabic, Hebrew and Urdu only, with the code always left-to-right', () => {
    expect([...RTL_LANGUAGES].sort()).toEqual(['ar', 'he', 'ur']);
    for (const l of LANGUAGES) {
      const m = renderLoginEmail(input(l));
      const rtl = RTL_LANGUAGES.has(l);
      expect(m.html.includes('dir="rtl"'), l).toBe(rtl);
      expect(m.html.includes('<html lang="' + (l === 'pt_BR' ? 'pt-BR' : l === 'zh_Hant' ? 'zh-Hant' : l) + '" dir="' + (rtl ? 'rtl' : 'ltr') + '">'), l).toBe(true);
      expect(m.html, l).toMatch(/<p dir="ltr"[^>]*>048213<\/p>/);
    }
  });

  it('escapes anything that could break out of the HTML', () => {
    const m = renderLoginEmail({ to: 'a@example.test', language: 'en', code: '<b>1</b>', link: 'https://x.test/?a=1&b="2"><script>' });
    expect(m.html).not.toContain('<script>');
    expect(m.html).not.toContain('<b>1</b>');
    expect(m.html).toContain('&lt;b&gt;1&lt;/b&gt;');
    expect(m.html).toContain('&amp;b=&quot;2&quot;&gt;&lt;script&gt;');
  });

  it('uses English for an unknown language', () => {
    expect(renderLoginEmail(input('xx')).subject).toBe(TEMPLATES.en!.subject);
  });

  it('leaves no placeholder behind', () => {
    for (const l of LANGUAGES) expect(renderLoginEmail(input(l)).html, l).not.toMatch(/undefined|\{\{|\$\{/);
  });
});

describe('normalizing the language', () => {
  it('maps what apps send to the 20 languages', () => {
    const cases: Record<string, string> = { en: 'en', EN: 'en', 'en-US': 'en', pt: 'pt_BR', 'pt-BR': 'pt_BR', pt_br: 'pt_BR', 'pt-PT': 'pt_BR', es: 'es', 'es-MX': 'es', 'es_419': 'es', zh: 'zh_Hant', 'zh-TW': 'zh_Hant', zh_Hant: 'zh_Hant', 'zh-HK': 'zh_Hant', 'zh-CN': 'en', zh_Hans: 'en', iw: 'he', 'he-IL': 'he', tl: 'fil', fil: 'fil', 'fil-PH': 'fil', ar: 'ar', 'ar-EG': 'ar', ja: 'ja', ko: 'ko', hi: 'hi', th: 'th', vi: 'vi', bn: 'bn', ur: 'ur', ru: 'ru', tr: 'tr', id: 'id', de: 'de', fr: 'fr', it: 'it' };
    for (const [input, want] of Object.entries(cases)) expect(normalizeLanguage(input), input).toBe(want);
  });
  it('falls back to English, never throwing', () => {
    for (const v of [undefined, null, 5, {}, '', '  ', 'xx', 'toString', '__proto__', 'constructor']) expect(normalizeLanguage(v), String(v)).toBe('en');
  });
});
