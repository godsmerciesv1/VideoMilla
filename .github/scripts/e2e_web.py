"""Drives the published web app as a person would, against the live server: get test credits for its own
wallet, write a script, analyse it and go on. Records every server answer and a screenshot of each step."""
import json
import os
import sys

from playwright.sync_api import sync_playwright

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from grant_credits import grant  # noqa: E402

URL, OUT = 'https://videomilla-app.pages.dev/', sys.argv[1]
LABELS = """[...document.querySelectorAll('flt-semantics')]
  .map(e => (e.getAttribute('aria-label') || [...e.childNodes].filter(n => n.nodeType == 3 || n.tagName == 'SPAN').map(n => n.textContent).join('')))
  .filter(Boolean)"""
FIND = """l => { const all = [...document.querySelectorAll('flt-semantics')].filter(e => ((e.getAttribute('aria-label') || e.textContent) || '').trim().startsWith(l));
  if (!all.length) return null; const r = all[all.length - 1].getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; }"""
SCRIPT = ('A small red kite gets loose on a windy hill. It sails over the village, past the old clock tower, '
          'and lands in the garden of a sleeping grandfather, who wakes up smiling.')

with sync_playwright() as p:
    browser = p.chromium.launch(channel='chrome', args=['--enable-unsafe-swiftshader'])
    page = browser.new_page(viewport={'width': 390, 'height': 844})
    answers = []

    def answered(r):
        if 'videomilla-api' in r.url and r.request.method != 'OPTIONS':
            path = r.url.split('/v1', 1)[-1]
            text = ''
            if r.status >= 400:
                try:
                    text = r.text()[:200]
                except Exception:
                    pass
            answers.append(f'{r.request.method} {path} -> {r.status} {text}')

    page.on('response', answered)
    page.on('pageerror', lambda e: answers.append(f'pageerror: {str(e)[:300]}'))
    page.on('requestfailed', lambda r: answers.append(f'failed: {r.url[:140]}') if 'videomilla-api' in r.url else None)

    def semantics():
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        page.wait_for_timeout(800)

    def show(step):
        page.wait_for_timeout(1500)
        page.screenshot(path=f'{OUT}/{step}.png')
        print(f'== {step}:', ' / '.join(x.replace('\n', ' ')[:70] for x in page.evaluate(LABELS)[:14]))
        for line in answers:
            print('   ', line)
        answers.clear()

    def tap(label, wait=1500):
        box = page.evaluate(FIND, label)
        # Scroll a button that is below the fold into view.
        for _ in range(8):
            if not box or 60 < box[1] < 830:
                break
            page.mouse.move(195, 450)
            page.mouse.wheel(0, 400)
            page.wait_for_timeout(700)
            box = page.evaluate(FIND, label)
        if not box:
            print('NOT FOUND:', label)
            return False
        page.mouse.click(*box)
        page.wait_for_timeout(wait)
        return True

    page.goto(URL)
    page.wait_for_timeout(9000)
    semantics()
    tap('Get started', 3000)
    show('1_home')
    tap('Credits balance', 4000)
    show('2_wallet')
    support = page.evaluate("document.body.innerText + ' ' + " + LABELS + ".join(' ')")
    import re
    found = re.search(r'Support ID\W+([A-HJ-NP-Z2-9]{8})', support)
    if not found:
        print('NO SUPPORT ID ON SCREEN')
        browser.close()
        sys.exit(1)
    grant(found[1], 20)
    # A fresh start reads the new balance, as reopening the app would.
    page.goto(URL)
    page.wait_for_timeout(9000)
    semantics()
    tap('Back', 2000)
    show('3_home_with_credits')
    tap('New video', 3000)
    box = page.evaluate(FIND, 'Write a script') or [195, 240]
    page.mouse.click(*box)
    page.wait_for_timeout(800)
    page.keyboard.type(SCRIPT, delay=5)
    page.wait_for_timeout(1500)
    show('4_script')
    tap('Analyze', 3000)
    for _ in range(45):
        if any('/structure' in a for a in answers):
            break
        page.wait_for_timeout(2000)
    page.wait_for_timeout(3000)
    show('5_after_analyze')
    def pictures(count, step):
        """Waits for picture answers, at most three minutes."""
        for _ in range(90):
            if sum('/image' in a for a in answers) >= count:
                break
            page.wait_for_timeout(2000)
        page.wait_for_timeout(4000)
        show(step)

    tap('Continue', 3000)
    show('6_style')
    tap('Continue', 4000)
    show('7_cast')
    if tap('Draw portraits', 2500):
        tap('Use credits', 3000)
        pictures(4, '8_portraits')
        for _ in range(6):
            page.mouse.move(195, 450)
            page.mouse.wheel(0, 500)
            page.wait_for_timeout(300)
        tap('Approve', 3000)
        show('9_approved')
    tap('Continue', 5000)
    show('10_shots')
    if tap('Make the pictures', 2500):
        tap('Use credits', 3000)
        pictures(3, '11_pictures')
        page.wait_for_timeout(30000)
        show('12_pictures_later')
    ok = bool(page.evaluate(FIND, 'Approve'))
    print('RESULT', 'pictures ready to approve' if ok else 'did not reach approval')
    browser.close()
    sys.exit(0 if ok else 1)
