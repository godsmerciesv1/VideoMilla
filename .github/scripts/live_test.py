"""Exercises the deployed server with throw-away devices. Prints one line per check and fails if any fails."""
import json
import sys
import urllib.error
import urllib.request
import uuid

sys.path.insert(0, __file__.rsplit('/', 1)[0])
from grant_credits import grant  # noqa: E402

API = 'https://videomilla-api.godsmerciesv1.workers.dev'
ORIGIN = 'https://videomilla-app.pages.dev'
failed = []


def call(method, path, body=None, device=None, headers=None):
    h = {'User-Agent': 'videomilla-live-test', 'Origin': ORIGIN, **(headers or {})}
    if body is not None:
        h['Content-Type'] = 'application/json'
    if device:
        h['Authorization'] = f"Device {device['deviceId']}.{device['secret']}"
    req = urllib.request.Request(API + path, data=None if body is None else json.dumps(body).encode(), headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=180) as r:
            status, got, raw = r.status, r.headers, r.read()
    except urllib.error.HTTPError as e:
        status, got, raw = e.code, e.headers, e.read()
    if 'json' in (got.get('Content-Type') or ''):
        return status, got, json.loads(raw or b'{}')
    return status, got, raw


def check(name, ok, detail=''):
    print(('PASS ' if ok else 'FAIL ') + name + (f'  [{str(detail)[:300]}]' if detail != '' else ''))
    if not ok:
        failed.append(name)


def key():
    return 'live-' + uuid.uuid4().hex


def new_device():
    status, _, body = call('POST', '/v1/session', {'platform': 'web'})
    check('a new device registers', status == 201, status)
    return body


status, got, _ = call('OPTIONS', '/v1/session', headers={'Access-Control-Request-Method': 'POST'})
check('the web app is allowed to call the server', got.get('Access-Control-Allow-Origin') == ORIGIN, status)

a = new_device()
status, _, body = call('GET', '/v1/balance', device=a)
check('balance is empty and has a Support ID', status == 200 and body.get('balance') == 0 and body.get('support_id'), status)
support = body['support_id']
status, _, config = call('GET', '/v1/config', device=a)
check('config is served without the spend caps', status == 200 and 'caps' not in config, status)

script = ('A small red kite gets loose on a windy hill. It sails over the village, past the old clock tower, '
          'and lands in the garden of a sleeping grandfather, who wakes up smiling.')
analysis = {'script': script, 'language': 'en', 'style': 'storybook', 'target_length_s': 15, 'project_id': 'livetest'}
status, _, body = call('POST', '/v1/structure', analysis, a, {'X-Idempotency-Key': key()})
check('no analysis before credits', status == 402, (status, body))
status, _, _ = call('POST', '/v1/hooks/polar', {'type': 'order.paid'})
check('an unsigned payment notice is refused', status == 401, status)
status, _, body = call('POST', '/v1/checkout/polar', {'product_id': 'credits_160'}, a)
check('buying is switched off', status == 403, (status, body))
status, _, body = call('POST', '/v1/auth/google', {'id_token': 'x.y.z'}, a)
check('Google sign-in refuses', 400 <= status < 500, (status, body))

check('test credits arrive', grant(support, 10) == 10)
status, _, body = call('POST', '/v1/structure', analysis, a, {'X-Idempotency-Key': key()})
ok = status == 200 and body.get('scenes')
shots = [s for sc in body['scenes'] for s in sc['shots']] if ok else []
check('a real script is analysed', ok, (body.get('title'), len(shots), 'shots') if ok else (status, body))

if shots:
    shot = shots[0]
    cast = [c for c in body.get('characters', []) if c['id'] in shot.get('character_ids', [])]
    picture = {'style': 'storybook', 'visual': shot['visual'], 'project_id': 'livetest', 'characters': cast[:2]}
    once = key()
    status, _, made = call('POST', '/v1/image', picture, a, {'X-Idempotency-Key': once})
    check('a real picture is made', status == 200, len(made) if status == 200 else (status, made))
    _, _, w = call('GET', '/v1/balance', device=a)
    check('it cost one credit', w.get('balance') == 9, w.get('balance'))

    b = new_device()
    _, _, w = call('GET', '/v1/balance', device=b)
    grant(w['support_id'], 1)
    status, _, made = call('POST', '/v1/image', picture, b, {'X-Idempotency-Key': key()})
    check('the last credit can be spent', status == 200, status)
    status, _, made = call('POST', '/v1/image', picture, b, {'X-Idempotency-Key': key()})
    check('an empty wallet is refused by the real database', status == 402, (status, made if status != 200 else ''))

status, _, voice = call('POST', '/v1/tts', {'text': 'The red kite flew over the village.', 'language': 'en', 'preview': True}, a, {'X-Idempotency-Key': key()})
check('a narration preview is spoken', status == 200, len(voice) if status == 200 else (status, voice))

print(f'{len(failed)} failed')
sys.exit(1 if failed else 0)
