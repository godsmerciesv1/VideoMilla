"""Opens the published web app in a real browser, waits, and records what is on screen. Fails if the app
never gets past its loading spinner."""
import sys
from playwright.sync_api import sync_playwright

url, out = sys.argv[1], sys.argv[2]
LABELS = """[...document.querySelectorAll('flt-semantics')]
  .map(e => (e.getAttribute('aria-label') || [...e.childNodes].filter(n => n.nodeType == 3 || n.tagName == 'SPAN').map(n => n.textContent).join('')))
  .filter(Boolean)"""

with sync_playwright() as p:
    # The runner's own Chrome: Playwright's bundled browser does not install on every runner image.
    browser = p.chromium.launch(channel='chrome', args=['--enable-unsafe-swiftshader'])
    page = browser.new_page(viewport={'width': 390, 'height': 844})
    errors = []
    page.on('console', lambda m: errors.append(f'{m.type}: {m.text[:300]}') if m.type in ('error', 'warning') else None)
    page.on('pageerror', lambda e: errors.append(f'pageerror: {str(e)[:400]}'))
    page.on('requestfailed', lambda r: errors.append(f'failed: {r.url[:160]}'))
    page.goto(url)
    labels = []
    for second in range(2, 62, 2):
        page.wait_for_timeout(2000)
        page.evaluate("document.querySelector('flt-semantics-placeholder')?.click()")
        labels = page.evaluate(LABELS)
        if len(labels) > 1:
            print(f'on screen after about {second} s')
            break
    page.wait_for_timeout(1500)
    page.screenshot(path=f'{out}/live.png')
    print('labels:', ' / '.join(x[:60] for x in labels[:12]))
    for line in errors[:30]:
        print(line)
    browser.close()
    sys.exit(0 if len(labels) > 1 else 1)
