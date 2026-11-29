#!/bin/bash
# Keep a table open for visitors (judges, friends) so one person can play a full round of three.
# A bot opens an empty table; as soon as a visitor seals a pick there, two bot regulars sit down
# with random picks, reveal them when the hourglass turns, settle the round when the reveal window
# closes, and claim what they won. A table nobody joined is settled empty, which frees its slot.
# A new table opens whenever no table is still taking seats. An idle table costs its open and
# settle: about 0.6 GNOT on Onyx, mostly the storage deposit for the new round, so longer sealing
# windows mean fewer tables and lower cost. The bots pay for seats only when someone is playing.
#
# Usage: testnet-keeper.sh <funder key> [hours] [commitSecs] [revealSecs] [bot1 bot2]
#   defaults: 12 hours (fractions allowed), 1800 + 1800 seconds (the Standard preset), bots p2 p3
# Bots join only while at least 90 seconds of the sealing window are left. Each bot is topped up
# to 5 GNOT from the funder when it runs low. Picks and salts are saved to ~/.taproom-keeper/
# before each Join, so a restart (or a person) can still reveal them. Every transaction is logged
# with its block and hash. Stop with Ctrl+C; run it again to resume.
# Env: RPC (default https://rpc.onyx.testnets.gno.land:443), CHAIN (default onyx-1).
set -u
SD="$(cd "$(dirname "$0")" && pwd)"
# set before lib.sh, whose defaults point at a local chain
RPC="${RPC:-https://rpc.onyx.testnets.gno.land:443}"
CHAIN="${CHAIN:-onyx-1}"
source "$SD/lib.sh"
FUNDER="${1:-}"; HOURS="${2:-12}"; COMMIT="${3:-1800}"; REVEAL="${4:-1800}"
BOTS=("${5:-p2}" "${6:-p3}")
[ -n "$FUNDER" ] || { echo "usage: testnet-keeper.sh <funder key> [hours] [commitSecs] [revealSecs] [bot1 bot2]"; exit 1; }
NODE_CHAIN="$(curl -s "${RPC%/}/status" | sed -n 's/.*"network": *"\([^"]*\)".*/\1/p')"
[ "$NODE_CHAIN" = "$CHAIN" ] || { echo "refusing: $RPC reports chain '$NODE_CHAIN', expected '$CHAIN'"; exit 1; }
DIR="$HOME/.taproom-keeper"
TABLES="$DIR/$CHAIN.tables"   # rounds this keeper opened
SEATS="$DIR/$CHAIN.txt"       # lines: <round> <bot> <pick> <salt>
DONE="$DIR/$CHAIN.done"       # rounds settled and claimed
mkdir -p "$DIR"; touch "$TABLES" "$SEATS" "$DONE"
TOPUP=5000000; LOW=2500000; JOIN_BEFORE=90

log() { echo "$(date -u +%FT%TZ) $*"; }
addr() { gnokey list | awk -v k="$1" '$2 == k { for (i = 1; i < NF; i++) if ($i == "addr:") print $(i + 1) }'; }
BOT_ADDRS="$(addr "${BOTS[0]}") $(addr "${BOTS[1]}")"
balance() { gnokey query "bank/balances/$1" -remote "$RPC" 2>&1 | sed -n 's/^data: "\([0-9]*\)ugnot"/\1/p'; }
chain_time() { date -d "$(curl -s "${RPC%/}/status" | sed -n 's/.*"latest_block_time": *"\([^"]*\)".*/\1/p')" +%s; }
qv() { gnokey query vm/qeval -data "$PKG.$1" -remote "$RPC" 2>&1 | sed -n 's/^data: //p'; }
# round_info <round>: "<commitEnd> <revealEnd> <settled> <seats> <visitor seats> <winners>"
round_info() {
  qv "RoundJSON($1)" | python3 -c '
import json, sys
s = sys.stdin.read().strip()
try:
    r = json.loads(json.loads(s[1:s.rindex(" string)")]))
except ValueError:  # the node did not answer (RPC hiccup): skip this table until the next pass
    sys.exit(0)
bots = sys.argv[1].split()
seats = [e["addr"] for e in r["entries"]]
won = ",".join(w[-6:] for w in r["winners"]) or "-"
print(r["commitEnd"], r["revealEnd"], r["settled"], len(seats), sum(a not in bots for a in seats), won)' "$BOT_ADDRS"
}
revealed() { # <round> <address>
  qv "RoundJSON($1)" | python3 -c '
import json, sys
s = sys.stdin.read().strip()
try:
    r = json.loads(json.loads(s[1:s.rindex(" string)")]))
except ValueError:  # the node did not answer (RPC hiccup): skip this table until the next pass
    sys.exit(0)
print(any(e["addr"] == sys.argv[1] and e["revealed"] for e in r["entries"]))' "$2"
}
call() { # <key> <func> <gas wanted> <send or ""> [args...]; logs the result
  local key=$1 fn=$2 gas=$3 send=$4; shift 4
  local a=(); for x in "$@"; do a+=(-args "$x"); done; [ -n "$send" ] && a+=(-send "$send")
  local out; out=$(echo "" | gnokey maketx call -pkgpath "$PKG" -func "$fn" "${a[@]}" -gas-wanted "$gas" -gas-fee "$(( gas / 1000 ))ugnot" \
    -chainid "$CHAIN" -remote "$RPC" -broadcast -insecure-password-stdin "$key" 2>&1)
  if echo "$out" | grep -q '^OK!'; then
    log "$fn $* by $key: block $(echo "$out" | sed -n 's/^HEIGHT: *//p') tx $(echo "$out" | sed -n 's/^TX HASH: *//p')"
  else
    log "FAILED $fn $* by $key: $( { echo "$out" | grep -m1 'Data:'; echo "$out" | grep -m1 -E 'panic|Error'; } | head -1)"; return 1
  fi
}
topup() {
  local k a b; for k in "${BOTS[@]}"; do
    a=$(addr "$k"); b=$(balance "$a"); b=${b:-0}
    if [ "$b" -lt "$LOW" ]; then
      echo "" | gnokey maketx send -to "$a" -send "$(( TOPUP - b ))ugnot" -gas-wanted 2000000 -gas-fee 2000ugnot \
        -chainid "$CHAIN" -remote "$RPC" -broadcast -insecure-password-stdin "$FUNDER" 2>&1 | grep -q '^OK!' &&
        log "topped up $k with $(( TOPUP - b )) ugnot" || log "FAILED top-up of $k"
    fi
  done
}

open_table() {
  local creator=${BOTS[$(( RANDOM % 2 ))]}
  topup   # opening a table pays gas and a storage deposit too
  call "$creator" NewRound 20000000 "" "$COMMIT" "$REVEAL" 0 || return
  local id=$(( $(qv 'RoundCount()' | sed -n 's/(\([0-9]*\) int)/\1/p') - 1 ))
  echo "$id" >> "$TABLES"; log "table $id open and empty: $(( COMMIT / 60 )) + $(( REVEAL / 60 )) min"
}

seat_bots() { # <round>
  local k a pick salt
  topup
  for k in "${BOTS[@]}"; do
    a=$(addr "$k"); pick=$(( RANDOM % 61 + 5 )); salt=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
    echo "$1 $k $pick $salt" >> "$SEATS"   # before Join, so it is never lost
    call "$k" Join 30000000 1000000ugnot "$1" "$(printf '%s' "$1:$a:$pick:$salt" | sha256sum | cut -d' ' -f1)"
  done
}

# One pass over every unfinished table: seat bots, reveal, settle, claim. Sets TAKING_SEATS=1 when
# some table is still in its sealing window.
tend() {
  local t=$1 id cend rend settled seats visitors won k pick salt c
  TAKING_SEATS=0
  for id in $(sort -nu "$TABLES"); do
    grep -qx "$id" "$DONE" && continue
    read -r cend rend settled seats visitors won < <(round_info "$id")
    [ -n "${cend:-}" ] || continue
    if [ "$t" -lt "$cend" ]; then
      TAKING_SEATS=1
      if [ "$visitors" -gt 0 ] && ! grep -q "^$id " "$SEATS" && [ $(( cend - t )) -gt "$JOIN_BEFORE" ]; then
        log "table $id: $visitors visitor(s) seated, bots sit down"; seat_bots "$id"
      fi
    elif [ "$t" -lt "$rend" ]; then
      while read -r _ k pick salt; do
        [ "$(revealed "$id" "$(addr "$k")")" = "True" ] || call "$k" Reveal 30000000 "" "$id" "$pick" "$salt"
      done < <(awk -v id="$id" '$1 == id' "$SEATS")
    elif [ "$settled" = "False" ]; then
      call "${BOTS[0]}" Settle 80000000 "" "$id"
    else
      for k in "${BOTS[@]}"; do
        c=$(qv "Claimable(\"$(addr "$k")\")" | sed -n 's/(\([0-9]*\) int64)/\1/p')
        [ "${c:-0}" -gt 0 ] && call "$k" Claim 20000000 ""
      done
      echo "$id" >> "$DONE"; log "table $id finished: $seats seats ($visitors visitors), winners $won"
    fi
  done
}

END=$(( $(date +%s) + $(awk -v h="$HOURS" 'BEGIN { print int(h * 3600) }') ))
log "keeper on $CHAIN for $HOURS h: tables of $(( COMMIT / 60 )) + $(( REVEAL / 60 )) min, bots ${BOTS[*]}, realm $PKG"
while [ "$(date +%s)" -lt "$END" ]; do
  tend "$(chain_time)"
  [ "$TAKING_SEATS" = 1 ] || open_table
  sleep 30
done
log "time is up: no new tables; finishing the open ones"
while [ -n "$(comm -23 <(sort -u "$TABLES") <(sort -u "$DONE"))" ]; do
  tend "$(chain_time)"
  sleep 30
done
log "all tables finished"
