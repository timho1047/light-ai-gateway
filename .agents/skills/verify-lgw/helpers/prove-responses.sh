#!/usr/bin/env bash
# Drive the Responses surface and leave an auditable proof in EVIDENCE_DIR.
#
#   prove-responses.sh [run-name]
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
printf '{"model":"%s","input":"ping","max_output_tokens":32}' "$MODEL" > "$E/responses.request.json"

status=$(curl -sS -D "$E/responses.headers" -o "$E/responses.response.json" -w '%{http_code}' \
  -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  --data-binary @"$E/responses.request.json" "$GATEWAY_URL/v1/responses")
printf '%s\n' "$status" > "$E/responses.status"

stream_status=$(curl -sS -N -D "$E/responses.stream-headers" -o "$E/responses.sse" -w '%{http_code}' \
  -H "Authorization: Bearer $LOCAL_KEY" -H 'Content-Type: application/json' \
  --data-binary '{"model":"'"$MODEL"'","input":"ping","max_output_tokens":32,"stream":true}' \
  "$GATEWAY_URL/v1/responses")
printf '%s\n' "$stream_status" > "$E/responses.stream-status"

grep -F '"path": "/v1/responses"' "$UPSTREAM_LOG" > "$E/upstream-responses.jsonl" || true

for _ in $(seq 1 30); do
  "$LGW" --color never --config "$CONFIG" tail --limit 20 > "$E/tail.txt" 2>/dev/null || true
  [ "$(grep -cF "$MODEL" "$E/tail.txt" || true)" -ge 2 ] && break
  sleep 0.1
done
for _ in $(seq 1 30); do
  "$LGW" --color never --config "$CONFIG" usage --since 24h --group-by provider,model > "$E/usage.txt" 2>/dev/null || true
  grep -Fq "$MODEL" "$E/usage.txt" && break
  sleep 0.1
done

python3 - "$E" "$MODEL" <<'PY'
import json
import pathlib
import sys

e = pathlib.Path(sys.argv[1])
model = sys.argv[2]

assert (e / 'responses.status').read_text().strip() == '200', 'the JSON path failed'
body = json.loads((e / 'responses.response.json').read_text())
assert body['object'] == 'response', body.get('object')
assert body['status'] == 'completed', body.get('status')
assert body['output'][0]['content'][0]['text'], 'empty assistant output'
usage = body['usage']
assert (usage['input_tokens'], usage['output_tokens'], usage['total_tokens']) == (9, 5, 14), usage
assert usage['input_tokens_details']['cached_tokens'] == 2, usage
assert (e / 'responses.stream-status').read_text().strip() == '200', 'the SSE path failed'

sse = (e / 'responses.sse').read_text()
assert '[DONE]' not in sse, 'the Responses surface has no [DONE] sentinel'
order = ['event: response.created', 'event: response.output_text.delta', 'event: response.completed']
positions = [sse.find(marker) for marker in order]
assert all(p >= 0 for p in positions), f'missing event: {positions}'
assert positions == sorted(positions), f'events out of order: {positions}'
assert sse.rstrip().endswith('}'), 'the stream ended before the terminal event payload'

lines = [line for line in (e / 'upstream-responses.jsonl').read_text().splitlines() if line.strip()]
assert len(lines) == 2, f'expected two upstream Responses calls, saw {len(lines)}'
seen = [json.loads(line) for line in lines]
for entry in seen:
    assert entry['authorization'] == 'Bearer verify-key', entry['authorization']
    assert entry['body']['model'] == model, entry['body'].get('model')
    assert 'stream_options' not in entry['body'], 'the gateway injected stream_options'
assert any(entry['body'].get('stream') is True for entry in seen), 'no upstream call streamed'

tail = (e / 'tail.txt').read_text()
assert tail.count(model) >= 2, 'tail is missing a Responses request'
assert tail.count('ok') >= 2, 'a Responses request was not settled as ok'
assert model in (e / 'usage.txt').read_text(), 'usage report has no row for the model'
print('PASS: responses JSON and SSE relayed, upstream bytes carry no stream_options, ledger settled')
PY

printf 'evidence: %s\n' "$E"
