#!/usr/bin/env bash
# Agent 2 — Backend Core API smoke tests (curl).
# Usage: ./scripts/test-api.sh [base_url]   (default http://localhost:3000)
# Exits non-zero on the first failed check. Creates test users/posts in the
# local dev DB; safe to re-run (usernames are suffixed with a timestamp).
set -u
BASE="${1:-http://localhost:3000}"
SUF="$(date +%s)"
fail() { echo "FAIL: $1"; exit 1; }
ok()   { echo "ok: $1"; }

code=$(curl -s -o /tmp/pi_health.json -w '%{http_code}' "$BASE/health")
[ "$code" = 200 ] || fail "health returned $code"
grep -q '"db":"sqlite"' /tmp/pi_health.json && grep -q '"storage":"local"' /tmp/pi_health.json || fail "health body unexpected: $(cat /tmp/pi_health.json)"
ok "health (sqlite/local)"

# --- validation: short password + bad email must be rejected ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/auth/register" -H 'Content-Type: application/json' -d '{"username":"x","email":"bad","password":"123"}')
[ "$code" = 400 ] || fail "bad register should be 400, got $code"
ok "register validation (400)"

# --- register bob (public) + carol (private) ---
BOB=$(curl -s -X POST "$BASE/auth/register" -H 'Content-Type: application/json' -d "{\"username\":\"bob$SUF\",\"email\":\"bob$SUF@example.com\",\"password\":\"bob12345\"}")
BOB_TOKEN=$(echo "$BOB" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
BOB_ID=$(echo "$BOB" | python3 -c 'import sys,json;print(json.load(sys.stdin)["user"]["id"])')
[ -n "$BOB_TOKEN" ] || fail "bob register: $BOB"
ok "register bob id=$BOB_ID"

CAROL=$(curl -s -X POST "$BASE/auth/register" -H 'Content-Type: application/json' -d "{\"username\":\"carol$SUF\",\"email\":\"carol$SUF@example.com\",\"password\":\"carol12345\",\"is_private\":true}")
CAROL_TOKEN=$(echo "$CAROL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
CAROL_ID=$(echo "$CAROL" | python3 -c 'import sys,json;print(json.load(sys.stdin)["user"]["id"])')
[ -n "$CAROL_TOKEN" ] || fail "carol register: $CAROL"
ok "register carol (private) id=$CAROL_ID"

# --- login: wrong password 401, correct 200 ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/auth/login" -H 'Content-Type: application/json' -d "{\"username\":\"bob$SUF\",\"password\":\"wrong\"}")
[ "$code" = 401 ] || fail "wrong password should be 401, got $code"
LOGIN=$(curl -s -X POST "$BASE/auth/login" -H 'Content-Type: application/json' -d "{\"username\":\"bob$SUF\",\"password\":\"bob12345\"}")
echo "$LOGIN" | grep -q '"username":"bob'"$SUF"'"' || fail "login failed: $LOGIN"
ok "login wrong=401, correct=200"

# --- single post + feed ---
P1=$(curl -s "$BASE/posts/1")
echo "$P1" | grep -q '"id":1' || fail "GET /posts/1: $P1"
ok "GET /posts/1"
FEED=$(curl -s "$BASE/posts")
echo "$FEED" | grep -q '"posts"' || fail "GET /posts: $FEED"
ok "GET /posts feed"

# --- create post (multipart image) as bob ---
NEWPOST=$(curl -s -X POST "$BASE/posts" -H "Authorization: Bearer $BOB_TOKEN" -F "image=@backend/uploads/seed-1.jpg" -F "caption=Bob test post $SUF")
POST_ID=$(echo "$NEWPOST" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])' 2>/dev/null)
[ -n "$POST_ID" ] || fail "create post: $NEWPOST"
ok "POST /posts id=$POST_ID"

# --- like toggle, DELETE like, comment ---
LIKE=$(curl -s -X POST "$BASE/posts/$POST_ID/like" -H "Authorization: Bearer $BOB_TOKEN")
echo "$LIKE" | grep -q '"liked":true' || fail "like: $LIKE"
UNLIKE=$(curl -s -X DELETE "$BASE/posts/$POST_ID/like" -H "Authorization: Bearer $BOB_TOKEN")
echo "$UNLIKE" | grep -q '"liked":false' || fail "unlike: $UNLIKE"
ok "POST like + DELETE like"
COMMENT=$(curl -s -X POST "$BASE/posts/$POST_ID/comments" -H "Authorization: Bearer $BOB_TOKEN" -H 'Content-Type: application/json' -d '{"text":"Nice post!"}')
echo "$COMMENT" | grep -q 'Nice post!' || fail "comment: $COMMENT"
COMMENTS=$(curl -s "$BASE/posts/$POST_ID/comments")
echo "$COMMENTS" | grep -q 'Nice post!' || fail "get comments: $COMMENTS"
ok "POST + GET comments"

# --- follow: bob follows private carol -> pending ---
FOLLOW=$(curl -s -X POST "$BASE/users/$CAROL_ID/follow" -H "Authorization: Bearer $BOB_TOKEN")
echo "$FOLLOW" | grep -q '"follow_status":"pending"' || fail "follow private should be pending: $FOLLOW"
ok "follow private carol -> pending"
# carol's posts hidden from bob while pending
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $BOB_TOKEN" "$BASE/users/$CAROL_ID/posts")
[ "$code" = 403 ] || fail "private posts should be 403 while pending, got $code"
ok "private posts 403 while pending"
# carol lists + accepts the request
REQS=$(curl -s -H "Authorization: Bearer $CAROL_TOKEN" "$BASE/follow-requests")
REQ_ID=$(echo "$REQS" | python3 -c 'import sys,json;d=json.load(sys.stdin)["requests"];print(d[0]["id"] if d else "")')
[ -n "$REQ_ID" ] || fail "follow-requests list: $REQS"
ACC=$(curl -s -X POST "$BASE/follow-requests/$REQ_ID/accept" -H "Authorization: Bearer $CAROL_TOKEN")
echo "$ACC" | grep -q '"follow_status":"accepted"' || fail "accept: $ACC"
PROFILE=$(curl -s -H "Authorization: Bearer $BOB_TOKEN" "$BASE/users/$CAROL_ID")
echo "$PROFILE" | grep -q '"follow_status":"accepted"' || fail "profile after accept: $PROFILE"
echo "$PROFILE" | grep -q '"follower_count":1' || fail "follower_count should be 1: $PROFILE"
ok "follow-request accept, follower_count=1"
# bob can now see carol's posts (200, empty list)
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $BOB_TOKEN" "$BASE/users/$CAROL_ID/posts")
[ "$code" = 200 ] || fail "private posts should be 200 after accept, got $code"
# followers / following lists
FLWRS=$(curl -s -H "Authorization: Bearer $BOB_TOKEN" "$BASE/users/$CAROL_ID/followers")
echo "$FLWRS" | grep -q "bob$SUF" || fail "followers list: $FLWRS"
ok "followers list"
# unfollow
UNF=$(curl -s -X POST "$BASE/users/$CAROL_ID/unfollow" -H "Authorization: Bearer $BOB_TOKEN")
echo "$UNF" | grep -q '"is_following":false' || fail "unfollow: $UNF"
ok "unfollow"

# --- logout revokes the token ---
OUT=$(curl -s -X POST "$BASE/auth/logout" -H "Authorization: Bearer $BOB_TOKEN")
echo "$OUT" | grep -q '"ok":true' || fail "logout: $OUT"
code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $BOB_TOKEN" "$BASE/posts")
# feed is optional-auth: a revoked token is treated as anonymous, still 200.
# Prove revocation on a protected route instead:
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/posts/1/like" -H "Authorization: Bearer $BOB_TOKEN")
[ "$code" = 401 ] || fail "revoked token should be 401 on protected route, got $code"
ok "logout revokes token (401 on protected route)"

# --- invalid id ---
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/posts/abc")
[ "$code" = 400 ] || fail "invalid post id should be 400, got $code"
ok "invalid id -> 400"

echo "ALL BACKEND CORE API TESTS PASSED"
