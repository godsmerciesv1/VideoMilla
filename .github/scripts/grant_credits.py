"""Adds test credits to one wallet, found by the Support ID shown on the Wallet screen. For testing before
purchases exist. It is recorded like a purchase (channel `test`), so the ledger still adds up.
Usage: grant_credits.py SUPPORT_ID CREDITS   (run from worker/, with the Cloudflare secrets in the environment)"""
import json
import re
import secrets
import subprocess
import sys


def grant(support_id: str, credits: int) -> int:
    support_id = support_id.strip().upper().replace('-', '').replace(' ', '')
    # The only values put into the SQL are these two, and both are checked to the character.
    if not re.fullmatch(r'[A-HJ-NP-Z2-9]{8}', support_id):
        raise SystemExit('The Support ID is the 8 characters shown on the Wallet screen.')
    if not 1 <= credits <= 500:
        raise SystemExit('Credits must be from 1 to 500.')
    ref = 'test-grant:' + secrets.token_hex(12)
    who = f"FROM wallets WHERE support_id='{support_id}' AND deleted=0"
    sql = (
        f"INSERT INTO purchases(ref_hash,wallet_id,channel,credits,state) SELECT '{ref}',id,'test',{credits},'paid' {who};"
        f"INSERT INTO ledger(wallet_id,delta,kind,ref) SELECT id,{credits},'purchase','{ref}' {who};"
        f"UPDATE wallets SET balance=balance+{credits}, ever_purchased=1 WHERE support_id='{support_id}' AND deleted=0;"
        f"SELECT balance {who};"
    )
    out = subprocess.run(['npx', 'wrangler', 'd1', 'execute', 'videomilla-db', '--remote', '--json', '--config', 'wrangler.toml', '--command', sql],
                         capture_output=True, text=True)
    if out.returncode:
        raise SystemExit(out.stdout[-2000:] + out.stderr[-2000:])
    rows = json.loads(out.stdout[out.stdout.index('['):])[-1]['results']
    if not rows:
        raise SystemExit('No wallet has that Support ID.')
    return rows[0]['balance']


if __name__ == '__main__':
    print('new balance:', grant(sys.argv[1], int(sys.argv[2])))
