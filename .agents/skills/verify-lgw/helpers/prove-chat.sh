#!/usr/bin/env bash
# Drive one chat completion and leave an auditable proof in EVIDENCE_DIR.
#
#   prove-chat.sh [run-name]
#
# Requires a run started by run.sh. Exits non-zero on the first failed
# assertion; the evidence files stay behind either way.

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
RUNS="$ROOT/.verify"
LGW="$ROOT/target/debug/lgw"

die() { printf 'verify-lgw: %s\n' "$*" >&2; exit 1; }

if [ -n "${1:-}" ]; then
  RUN_DIR="$RUNS/$1"
else
  [ -e "$RUNS/current" ] || die "no current run; start one first"
  RUN_DIR=$(cd -P "$RUNS/current" && pwd)
fi
[ -f "$RUN_DIR/env.sh" ] || die "no env.sh in $RUN_DIR"
# shellcheck disable=SC1090
source "$RUN_DIR/env.sh"

E="$EVIDENCE_DIR"
mkdir -p "$E"

printf 'driving %s with model %s\n' "$GATEWAY_URL" "$MODEL"
printf '{"model":"%s","messages":[{"role":"user","content":"ping"}]}' "$MODEL" > "$E/chat.request.json"

curl -sS -H "Authorization: Bearer $LOCAL_KEY" "$GATEWAY_URL/v1/usage" > "$E/usage.before.json"

status=$(curl -sS -D "$E/chat.headers" -o "$E/chat.response.json" -w '%{http_code}' \
  -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  --data-binary @"$E/chat.request.json" "$GATEWAY_URL/v1/chat/completions")
printf '%s\n' "$status" > "$E/chat.status"

curl -sS -H "Authorization: Bearer $LOCAL_KEY" "$GATEWAY_URL/v1/models" > "$E/models.json"
curl -sS -H "Authorization: Bearer $LOCAL_KEY" "$GATEWAY_URL/v1/usage" > "$E/usage.after.json"

grep -F '"path": "/v1/chat/completions"' "$UPSTREAM_LOG" > "$E/upstream-chat.jsonl" || true

"$LGW" --color never --config "$CONFIG" status > "$E/status.txt"

for _ in $(seq 1 30); do
  "$LGW" --color never --config "$CONFIG" tail --limit 20 > "$E/tail.txt" 2>/dev/null || true
  grep -Fq "$MODEL" "$E/tail.txt" && break
  sleep 0.1
done
for _ in $(seq 1 30); do
  "$LGW" --color never --config "$CONFIG" usage --since 24h --group-by provider,model > "$E/usage.txt" 2>/dev/null || true
  grep -Fq "$MODEL" "$E/usage.txt" && break
  sleep 0.1
done

python3 - "$E" "$MODEL" <<'PY'
import decimal
import json
import pathlib
import sys

e = pathlib.Path(sys.argv[1])
model = sys.argv[2]

status = (e / 'chat.status').read_text().strip()
assert status == '200', f'chat answered {status}'

body = json.loads((e / 'chat.response.json').read_text())
assert body['model'] == model, body.get('model')
assert body['choices'][0]['message']['content'], 'empty assistant content'
assert body['usage']['total_tokens'] == 14, body['usage']

lines = [line for line in (e / 'upstream-chat.jsonl').read_text().splitlines() if line.strip()]
assert lines, 'the fake provider saw no chat request'
seen = json.loads(lines[-1])
assert seen['authorization'] == 'Bearer verify-key', seen['authorization']
assert seen['body']['model'] == model, seen['body'].get('model')

before = json.loads((e / 'usage.before.json').read_text())
after = json.loads((e / 'usage.after.json').read_text())
before_used = decimal.Decimal(before['accounts'][0]['windows']['rolling']['used'])
after_used = decimal.Decimal(after['accounts'][0]['windows']['rolling']['used'])
assert after_used > before_used, f'rolling usage did not grow: {before_used} -> {after_used}'
assert after['accounts'][0]['state'] == 'active', after['accounts'][0]['state']

models = json.loads((e / 'models.json').read_text())
assert any(item['id'] == model for item in models['data']), models

assert model in (e / 'usage.txt').read_text(), 'usage report has no row for the model'
assert model in (e / 'tail.txt').read_text(), 'tail has no attempt for the model'
print('PASS: chat completion, upstream request, rolling usage and ledger agree')
PY

printf 'evidence: %s\n' "$E"