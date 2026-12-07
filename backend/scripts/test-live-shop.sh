#!/usr/bin/env bash
# Phase 5 — Live streaming + Shopping smoke tests (curl).
# Usage: ./scripts/test-live-shop.sh [base_url]   (default http://localhost:3000)
# Exits non-zero on the first failed check. Creates test users/posts in the
# local dev DB; safe to re-run (usernames are suffixed with a timestamp).
# Part 1 runs against $BASE in local-preview mode (no Agora env vars):
#   start -> list -> join -> viewers -> comment -> product -> tag -> shop
#   feed -> end, plus unauth 401s and non-owner 403s.
# Part 2 spins up a TEMP server on port 3101 with a throwaway SQLite DB
#   and FAKE Agora credentials to verify the Agora-mode branch: start
#   returns mode=agora + a "006" RTC token, and GET /live/:id/token
#   returns a token. The temp server is killed afterwards; the fake
#   credentials never touch a real Agora account.
set -u
BASE="${1:-http://localhost:3000}"
SUF="$(date +%s)"
fail() { echo "FAIL: $1"; exit 1; }
ok()   { echo "ok: $1"; }

code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/health")
[ "$code" = 200 ] || fail "health returned $code"
ok "health"

# --- register broadcaster (alice) + viewer (bob) + outsider (mallory) ---
mkuser() {
  curl -s -X POST "$BASE/auth/register" -H 'Content-Type: application/json' \
    -d "{\"username\":\"$1$SUF\",\"email\":\"$1$SUF@example.com\",\"password\":\"$1pass123\"}"
}
ALICE=$(mkuser livealice)
ALICE_TOKEN=$(echo "$ALICE" | jq -r ".token")
ALICE_ID=$(echo "$ALICE" | python3 -c 'import sys,json;print(json.load(sys.stdin)["user"]["id"])')
[ -n "$ALICE_TOKEN" ] || fail "register alice: $ALICE"
BOB=$(mkuser livebob)
BOB_TOKEN=$(echo "$BOB" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
BOB_ID=$(echo "$BOB" | python3 -c 'import sys,json;print(json.load(sys.stdin)["user"]["id"])')
[ -n "$BOB_TOKEN" ] || fail "register bob: $BOB"
MAL=$(mkuser livemal)
MAL_TOKEN=$(echo "$MAL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
[ -n "$MAL_TOKEN" ] || fail "register mallory: $MAL"
ok "registered alice id=$ALICE_ID, bob id=$BOB_ID, mallory"

# --- unauthenticated writes must be 401 ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/start" -H 'Content-Type: application/json' -d '{"title":"x"}')
[ "$code" = 401 ] || fail "unauth /live/start should be 401, got $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/products" -H 'Content-Type: application/json' -d '{"name":"x","price":1}')
[ "$code" = 401 ] || fail "unauth POST /products should be 401, got $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/1/comments" -H 'Content-Type: application/json' -d '{"text":"x"}')
[ "$code" = 401 ] || fail "unauth live comment should be 401, got $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/posts/1/tags" -H 'Content-Type: application/json' -d '{"product_id":1,"x":0.5,"y":0.5}')
[ "$code" = 401 ] || fail "unauth tag should be 401, got $code"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/live/1/token")
[ "$code" = 401 ] || fail "unauth /live/:id/token should be 401, got $code"
ok "unauth writes -> 401 (start, products, comment, tag, token)"

# --- start live (local mode: mode=local, no token) ---
START=$(curl -s -X POST "$BASE/live/start" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d '{"title":"Alice live test"}')
STREAM_ID=$(echo "$START" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
[ -n "$STREAM_ID" ] || fail "start live: $START"
echo "$START" | grep -q '"mode":"local"' || fail "expected mode=local in local-preview mode: $START"
echo "$START" | grep -q '"token"' && fail "local mode must not return a token: $START"
ok "POST /live/start id=$STREAM_ID mode=local (no token)"
# second start while live -> 409
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/start" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d '{"title":"again"}')
[ "$code" = 409 ] || fail "second start should be 409, got $code"
ok "second start while live -> 409"
# token endpoint in local mode -> 503
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $ALICE_TOKEN" "$BASE/live/$STREAM_ID/token")
[ "$code" = 503 ] || fail "token in local mode should be 503, got $code"
ok "GET /live/:id/token in local mode -> 503"

# --- list + get ---
LIST=$(curl -s "$BASE/live")
echo "$LIST" | grep -q "\"id\":$STREAM_ID" || fail "GET /live should list the stream: $LIST"
echo "$LIST" | grep -q '"mode":"local"' || fail "GET /live mode should be local: $LIST"
GET1=$(curl -s "$BASE/live/$STREAM_ID")
echo "$GET1" | grep -q '"status":"live"' || fail "GET /live/:id: $GET1"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/live/999999")
[ "$code" = 404 ] || fail "GET /live/999999 should be 404, got $code"
ok "GET /live + GET /live/:id (live), unknown -> 404"

# --- join / viewers (idempotent) ---
JOIN=$(curl -s -X POST "$BASE/live/$STREAM_ID/join" -H "Authorization: Bearer $BOB_TOKEN")
echo "$JOIN" | grep -q '"viewer_count":1' || fail "join should give viewer_count 1: $JOIN"
JOIN2=$(curl -s -X POST "$BASE/live/$STREAM_ID/join" -H "Authorization: Bearer $BOB_TOKEN")
echo "$JOIN2" | grep -q '"viewer_count":1' || fail "second join must stay at 1 (idempotent): $JOIN2"
VIEWERS=$(curl -s "$BASE/live/$STREAM_ID/viewers")
echo "$VIEWERS" | grep -q "livebob$SUF" || fail "viewers should list bob: $VIEWERS"
ok "join (idempotent) -> viewer_count 1, viewers list names bob"

# --- live comments ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/$STREAM_ID/comments" -H "Authorization: Bearer $BOB_TOKEN" -H 'Content-Type: application/json' -d '{"text":""}')
[ "$code" = 400 ] || fail "empty live comment should be 400, got $code"
CMT=$(curl -s -X POST "$BASE/live/$STREAM_ID/comments" -H "Authorization: Bearer $BOB_TOKEN" -H 'Content-Type: application/json' -d '{"text":"Hello live!"}')
echo "$CMT" | grep -q 'Hello live!' || fail "post comment: $CMT"
echo "$CMT" | grep -q '"socket_event":"live_comment"' || fail "comment should carry socket_event: $CMT"
CMTS=$(curl -s "$BASE/live/$STREAM_ID/comments")
echo "$CMTS" | grep -q 'Hello live!' || fail "get comments: $CMTS"
ok "POST + GET live comments (empty -> 400, socket_event present)"

# --- non-owner end -> 403 ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/$STREAM_ID/end" -H "Authorization: Bearer $BOB_TOKEN")
[ "$code" = 403 ] || fail "non-owner end should be 403, got $code"
ok "non-owner POST /live/:id/end -> 403"

# --- shopping: create product (validation + create) ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/products" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d '{"price":5}')
[ "$code" = 400 ] || fail "product without name should be 400, got $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/products" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d '{"name":"Bad","price":-1}')
[ "$code" = 400 ] || fail "negative price should be 400, got $code"
PROD=$(curl -s -X POST "$BASE/products" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d '{"name":"Test Tee","price":19.99,"currency":"USD","link":"https://example.com/tee"}')
PROD_ID=$(echo "$PROD" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
[ -n "$PROD_ID" ] || fail "create product: $PROD"
PRODS=$(curl -s "$BASE/products?user_id=$ALICE_ID")
echo "$PRODS" | grep -q 'Test Tee' || fail "list products by user: $PRODS"
ok "POST /products id=$PROD_ID (validation 400s), GET /products?user_id="

# --- alice creates a post, then tags the product on it ---
POST=$(curl -s -X POST "$BASE/posts" -H "Authorization: Bearer $ALICE_TOKEN" -F "image=@backend/uploads/seed-1.jpg" -F "caption=Shop test post $SUF")
POST_ID=$(echo "$POST" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])' 2>/dev/null)
[ -n "$POST_ID" ] || fail "create post for tagging: $POST"
ok "POST /posts id=$POST_ID (for tagging)"
# mallory (owns neither post nor product) may not tag -> 403
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/posts/$POST_ID/tags" -H "Authorization: Bearer $MAL_TOKEN" -H 'Content-Type: application/json' -d "{\"product_id\":$PROD_ID,\"x\":0.3,\"y\":0.4}")
[ "$code" = 403 ] || fail "outsider tag should be 403, got $code"
# tag with out-of-range coords -> clamped, not rejected
TAG=$(curl -s -X POST "$BASE/posts/$POST_ID/tags" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d "{\"product_id\":$PROD_ID,\"x\":1.5,\"y\":-0.2}")
echo "$TAG" | grep -q '"x":1' || fail "x should clamp to 1: $TAG"
echo "$TAG" | grep -q '"y":0' || fail "y should clamp to 0: $TAG"
echo "$TAG" | grep -q 'Test Tee' || fail "tag response should embed product: $TAG"
# re-tag same product moves it (update, not duplicate)
TAG2=$(curl -s -X POST "$BASE/posts/$POST_ID/tags" -H "Authorization: Bearer $ALICE_TOKEN" -H 'Content-Type: application/json' -d "{\"product_id\":$PROD_ID,\"x\":0.3,\"y\":0.4}")
echo "$TAG2" | grep -q '"x":0.3' || fail "re-tag should move to 0.3: $TAG2"
TAGS=$(curl -s "$BASE/posts/$POST_ID/tags")
echo "$TAGS" | grep -q 'Test Tee' || fail "GET tags: $TAGS"
echo "$TAGS" | python3 -c 'import sys,json;d=json.load(sys.stdin)["tags"];assert len(d)==1, d' || fail "re-tag must not duplicate the tag"
ok "POST /posts/:id/tags (outsider 403, clamp, re-tag moves, no dup) + GET tags"

# --- shop feeds ---
SHOP=$(curl -s "$BASE/shop")
echo "$SHOP" | grep -q 'Test Tee' || fail "GET /shop should list the product: $SHOP"
echo "$SHOP" | grep -q "\"id\":$POST_ID" || fail "GET /shop should list the tagged post: $SHOP"
USHOP=$(curl -s "$BASE/users/$ALICE_ID/shop")
echo "$USHOP" | grep -q 'Test Tee' || fail "GET /users/:id/shop: $USHOP"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/users/999999/shop")
[ "$code" = 404 ] || fail "unknown user shop should be 404, got $code"
ok "GET /shop + GET /users/:id/shop (unknown user -> 404)"

# --- leave, end, post-end behaviour ---
LEAVE=$(curl -s -X POST "$BASE/live/$STREAM_ID/leave" -H "Authorization: Bearer $BOB_TOKEN")
echo "$LEAVE" | grep -q '"viewer_count":0' || fail "leave should give viewer_count 0: $LEAVE"
END=$(curl -s -X POST "$BASE/live/$STREAM_ID/end" -H "Authorization: Bearer $ALICE_TOKEN")
echo "$END" | grep -q '"status":"ended"' || fail "end: $END"
LIST2=$(curl -s "$BASE/live")
echo "$LIST2" | grep -q '"streams":\[\]' || fail "live list should be empty after end: $LIST2"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/$STREAM_ID/join" -H "Authorization: Bearer $BOB_TOKEN")
[ "$code" = 409 ] || fail "join ended stream should be 409, got $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/live/$STREAM_ID/end" -H "Authorization: Bearer $ALICE_TOKEN")
[ "$code" = 409 ] || fail "end ended stream should be 409, got $code"
ok "leave -> 0 viewers, owner end -> ended, list empty, join/end again -> 409"

# --- Part 2: Agora-mode branch on a temp server (fake credentials) ---
TMPDB="$(mktemp -d)/agora-test.db"
AGORA_PORT=3101
AGORA_BASE="http://localhost:$AGORA_PORT"
( cd backend && PORT=$AGORA_PORT SQLITE_PATH="$TMPDB" \
  AGORA_APP_ID=fake-app-id-1234567890abcdef \
  AGORA_APP_CERTIFICATE=fake-cert-abcdef1234567890 \
  exec node server.js > /tmp/pi_agora_server.log 2>&1 & echo $! > /tmp/pi_agora.pid )
# NOTE: `exec` above matters — without it, $! is the subshell's PID and
# killing it orphans the node server (leaked port 3101).
trap 'kill "$(cat /tmp/pi_agora.pid 2>/dev/null)" 2>/dev/null; rm -f "$TMPDB"' EXIT
for i in $(seq 1 30); do
  curl -s -o /dev/null "$AGORA_BASE/health" && break
  sleep 0.5
done
curl -s -o /dev/null "$AGORA_BASE/health" || { cat /tmp/pi_agora_server.log; fail "temp Agora server did not start"; }
ok "temp Agora-mode server up on :$AGORA_PORT (fake credentials, throwaway DB)"
AREG=$(curl -s -X POST "$AGORA_BASE/auth/register" -H 'Content-Type: application/json' \
  -d "{\"username\":\"agoratester$SUF\",\"email\":\"agora$SUF@example.com\",\"password\":\"agora12345\"}")
ATOK=$(echo "$AREG" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
[ -n "$ATOK" ] || fail "temp server register: $AREG"
ASTART=$(curl -s -X POST "$AGORA_BASE/live/start" -H "Authorization: Bearer $ATOK" -H 'Content-Type: application/json' -d '{"title":"Agora mode test"}')
echo "$ASTART" | grep -q '"mode":"agora"' || fail "expected mode=agora with fake creds: $ASTART"
ATOKEN=$(echo "$ASTART" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("token",""))')
echo "$ATOKEN" | grep -q '^006' || fail "start should return a 006 RTC token: $ASTART"
ASID=$(echo "$ASTART" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
ok "Agora mode: start -> mode=agora, publisher token 006… (${#ATOKEN} chars)"
ATOK2=$(curl -s -H "Authorization: Bearer $ATOK" "$AGORA_BASE/live/$ASID/token")
echo "$ATOK2" | python3 -c 'import sys,json;d=json.load(sys.stdin);assert d["token"].startswith("006") and d["role"]=="publisher" and d["channel"], d' \
  || fail "GET /live/:id/token should return a 006 publisher token: $ATOK2"
ok "GET /live/:id/token -> 200, 006 token, role=publisher"
ALIST=$(curl -s "$AGORA_BASE/live")
echo "$ALIST" | grep -q '"mode":"agora"' || fail "GET /live mode should be agora: $ALIST"
ok "GET /live mode=agora on temp server"
# Stop the temp server and make sure it is really gone (a leaked server
# would break the next suite that uses port 3101).
kill "$(cat /tmp/pi_agora.pid)" 2>/dev/null
for i in $(seq 1 20); do
  curl -s -o /dev/null "$AGORA_BASE/health" || break
  sleep 0.5
done
if curl -s -o /dev/null "$AGORA_BASE/health"; then
  kill -9 "$(cat /tmp/pi_agora.pid)" 2>/dev/null
  sleep 1
  curl -s -o /dev/null "$AGORA_BASE/health" && fail "temp Agora server did not stop"
fi
trap - EXIT
rm -f "$TMPDB"
ok "temp Agora server stopped, throwaway DB removed"

echo "ALL PHASE 5 LIVE+SHOP CHECKS PASSED"
