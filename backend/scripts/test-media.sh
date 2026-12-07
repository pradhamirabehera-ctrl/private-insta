#!/usr/bin/env bash
# Phase 4 — Reels / Filters / Explore smoke tests (curl).
# Usage: ./scripts/test-media.sh [base_url]   (default http://localhost:3000)
# Exits non-zero on the first failed check. Creates test users/reels in
# the local dev DB; safe to re-run (usernames are suffixed with a timestamp).
# Requires ffmpeg/ffprobe on PATH for the test-clip fixtures (the same
# binaries the backend uses for probing/compression).
set -u
BASE="${1:-http://localhost:3000}"
SUF="$(date +%s)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $1"; exit 1; }
ok()   { echo "ok: $1"; }

command -v ffmpeg >/dev/null || fail "ffmpeg not found on PATH"
command -v ffprobe >/dev/null || fail "ffprobe not found on PATH"

code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/health")
[ "$code" = 200 ] || fail "health returned $code"
ok "health"

# --- fixtures: 2 s vertical 9:16 clip, 61 s clip, 2 s landscape clip ---
ffmpeg -v error -f lavfi -i "testsrc=duration=2:size=360x640:rate=30" -c:v libx264 -pix_fmt yuv420p -an "$TMP/reel-2s.mp4" \
  || fail "make 2s reel fixture"
ffmpeg -v error -f lavfi -i "testsrc=duration=61:size=160x90:rate=15" -c:v libx264 -pix_fmt yuv420p -an "$TMP/reel-61s.mp4" \
  || fail "make 61s reel fixture"
ffmpeg -v error -f lavfi -i "testsrc=duration=2:size=640x360:rate=30" -c:v libx264 -pix_fmt yuv420p -an "$TMP/reel-land.mp4" \
  || fail "make landscape fixture"
ok "test clips generated (2s 9:16, 61s, 2s landscape)"

# --- register a test user ---
REG=$(curl -s -X POST "$BASE/auth/register" -H 'Content-Type: application/json' \
  -d "{\"username\":\"reeler$SUF\",\"email\":\"reeler$SUF@example.com\",\"password\":\"reel12345\"}")
TOKEN=$(echo "$REG" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
[ -n "$TOKEN" ] || fail "register: $REG"
ok "register reeler$SUF"

# --- unauthenticated reel upload must be 401 ---
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/reels" -F "video=@$TMP/reel-2s.mp4")
[ "$code" = 401 ] || fail "unauth reel upload should be 401, got $code"
ok "POST /reels without auth -> 401"

# --- 61 s reel must be rejected (server-side ffprobe check) ---
code=$(curl -s -o /tmp/pi_61.json -w '%{http_code}' -X POST "$BASE/reels" \
  -H "Authorization: Bearer $TOKEN" -F "video=@$TMP/reel-61s.mp4" -F "caption=too long")
[ "$code" = 400 ] || fail "61s reel should be 400, got $code: $(cat /tmp/pi_61.json)"
grep -q '60 seconds' /tmp/pi_61.json || fail "61s error should mention 60 seconds: $(cat /tmp/pi_61.json)"
ok "POST /reels 61s clip -> 400 (60s limit enforced server-side)"

# --- upload a valid 2 s vertical reel ---
UP=$(curl -s -X POST "$BASE/reels" -H "Authorization: Bearer $TOKEN" \
  -F "video=@$TMP/reel-2s.mp4" -F "caption=Phase 4 test reel #sunset" -F "music=Sunny Days — Free Beat")
REEL_ID=$(echo "$UP" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
[ -n "$REEL_ID" ] || fail "reel upload: $UP"
echo "$UP" | grep -q '"duration_source":"ffprobe"' || fail "duration should be probed by ffprobe: $UP"
echo "$UP" | grep -q '"aspect_ratio":0.56' || fail "9:16 aspect should be 0.56: $UP"
echo "$UP" | grep -q '"thumbnail_url":' || fail "thumbnail missing: $UP"
ok "POST /reels 2s 9:16 id=$REEL_ID (ffprobe duration, aspect 0.56, thumbnail)"

# --- landscape clip is accepted but flagged ---
LAND=$(curl -s -X POST "$BASE/reels" -H "Authorization: Bearer $TOKEN" \
  -F "video=@$TMP/reel-land.mp4" -F "caption=landscape test")
echo "$LAND" | grep -q 'landscape' || fail "landscape clip should carry an aspect note: $LAND"
LAND_ID=$(echo "$LAND" | python3 -c 'import sys,json;print(json.load(sys.stdin)["id"])')
ok "POST /reels landscape accepted with aspect note id=$LAND_ID"

# --- trim: upload the 2 s clip trimmed to 0.5–1.5 s ---
TRIM=$(curl -s -X POST "$BASE/reels" -H "Authorization: Bearer $TOKEN" \
  -F "video=@$TMP/reel-2s.mp4" -F "caption=trimmed" -F "trim_start=0.5" -F "trim_end=1.5")
echo "$TRIM" | python3 -c 'import sys,json;d=json.load(sys.stdin);assert abs(d["duration_sec"]-1.0)<0.2, d' \
  || fail "trimmed reel should be ~1.0s: $TRIM"
ok "POST /reels trim 0.5–1.5s -> duration ~1.0s"

# --- reels feed + single reel ---
FEED=$(curl -s "$BASE/reels")
echo "$FEED" | grep -q "\"id\":$REEL_ID" || fail "GET /reels missing new reel: $FEED"
ONE=$(curl -s "$BASE/reels/$REEL_ID")
echo "$ONE" | grep -q '"caption":"Phase 4 test reel #sunset"' || fail "GET /reels/:id: $ONE"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/reels/999999")
[ "$code" = 404 ] || fail "GET /reels/999999 should be 404, got $code"
ok "GET /reels + GET /reels/:id (+ 404)"

# --- reel like toggle, unlike, comment ---
LIKE=$(curl -s -X POST "$BASE/reels/$REEL_ID/like" -H "Authorization: Bearer $TOKEN")
echo "$LIKE" | grep -q '"liked":true' || fail "reel like: $LIKE"
echo "$LIKE" | grep -q '"like_count":1' || fail "reel like_count should be 1: $LIKE"
UNLIKE=$(curl -s -X DELETE "$BASE/reels/$REEL_ID/like" -H "Authorization: Bearer $TOKEN")
echo "$UNLIKE" | grep -q '"liked":false' || fail "reel unlike: $UNLIKE"
LIKE2=$(curl -s -X POST "$BASE/reels/$REEL_ID/like" -H "Authorization: Bearer $TOKEN")
echo "$LIKE2" | grep -q '"liked":true' || fail "reel re-like: $LIKE2"
CMT=$(curl -s -X POST "$BASE/reels/$REEL_ID/comments" -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"text":"Great reel!"}')
echo "$CMT" | grep -q 'Great reel!' || fail "reel comment: $CMT"
CMTS=$(curl -s "$BASE/reels/$REEL_ID/comments")
echo "$CMTS" | grep -q 'Great reel!' || fail "get reel comments: $CMTS"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/reels/$REEL_ID/comments" \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"text":""}')
[ "$code" = 400 ] || fail "empty reel comment should be 400, got $code"
ok "reel like toggle + DELETE like + comments (+ empty comment 400)"

# --- delete: other user cannot, owner can ---
REG2=$(curl -s -X POST "$BASE/auth/register" -H 'Content-Type: application/json' \
  -d "{\"username\":\"reeler2$SUF\",\"email\":\"reeler2$SUF@example.com\",\"password\":\"reel12345\"}")
TOKEN2=$(echo "$REG2" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
code=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "$BASE/reels/$REEL_ID" -H "Authorization: Bearer $TOKEN2")
[ "$code" = 403 ] || fail "non-owner reel delete should be 403, got $code"
DEL=$(curl -s -X DELETE "$BASE/reels/$LAND_ID" -H "Authorization: Bearer $TOKEN")
echo "$DEL" | grep -q '"deleted":true' || fail "owner reel delete: $DEL"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/reels/$LAND_ID")
[ "$code" = 404 ] || fail "deleted reel should be 404, got $code"
ok "DELETE /reels/:id (403 non-owner, 200 owner, then 404)"

# --- explore tabs + aliases ---
for tab in for_you trending recent; do
  EXP=$(curl -s "$BASE/explore?tab=$tab")
  echo "$EXP" | grep -q "\"tab\":\"$tab\"" || fail "GET /explore?tab=$tab: $EXP"
  echo "$EXP" | grep -q '"posts"' || fail "explore $tab missing posts: $EXP"
  echo "$EXP" | grep -q '"reels"' || fail "explore $tab missing reels array: $EXP"
done
ok "GET /explore tabs for_you/trending/recent (posts + reels)"
for alias in trending recent; do
  EXP=$(curl -s "$BASE/explore/$alias")
  echo "$EXP" | grep -q "\"tab\":\"$alias\"" || fail "GET /explore/$alias: $EXP"
done
ok "GET /explore/trending + /explore/recent aliases"

# --- search: users, posts, hashtags ---
SU=$(curl -s "$BASE/search?q=alice&type=users")
echo "$SU" | grep -q '"username":"alice"' || fail "search users alice: $SU"
SP=$(curl -s "$BASE/search?q=coffee&type=posts")
echo "$SP" | grep -q 'Coffee and code' || fail "search posts coffee: $SP"
SH=$(curl -s "$BASE/search?q=sunset&type=hashtags")
echo "$SH" | grep -q '"tag":"sunset"' || fail "search hashtags sunset: $SH"
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE/search")
[ "$code" = 400 ] || fail "search without q should be 400, got $code"
ok "GET /search users/posts/hashtags (+ missing q 400)"

# --- image processing: FFmpeg path (Sharp not installed here) ---
SEED_IMG="$(ls "$PWD/uploads/seed-1.jpg" 2>/dev/null || ls backend/uploads/seed-1.jpg 2>/dev/null)"
[ -n "$SEED_IMG" ] || fail "no seed image found for process-image test"
PROC=$(curl -s -X POST "$BASE/media/process-image?filter=sepia&brightness=10&contrast=110&saturation=90" \
  -H "Authorization: Bearer $TOKEN" -F "image=@$SEED_IMG")
echo "$PROC" | grep -q '"engine":"ffmpeg"' || fail "process-image should use ffmpeg engine here: $PROC"
echo "$PROC" | grep -q '"filter_applied":false' || fail "named filter needs Sharp, should be false: $PROC"
echo "$PROC" | grep -q '"image_url":"/uploads/' || fail "process-image image_url: $PROC"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/media/process-image" -H "Authorization: Bearer $TOKEN")
[ "$code" = 400 ] || fail "process-image without file should be 400, got $code"
ok "POST /media/process-image (ffmpeg engine, filter_applied=false without Sharp)"

echo "ALL PHASE 4 BACKEND CHECKS PASSED"
