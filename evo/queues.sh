#!/usr/bin/env bash
# One replay job: queues.sh <old|new engine> <old|new queues> <seat>. Replays recorded build queues in s5clean, once at
# the recorded ticks (strict) and once with orders allowed to wait (repair). Logs timings only; results are encrypted.
set -euo pipefail
ENGINE=$1 QUEUES=$2 SEAT=$3
HERE=$(cd "$(dirname "$0")" && pwd); W=$RUNNER_TEMP/w; mkdir -p "$W/q" "$W/out"
set -a; source "$HERE/queues.env"; set +a
source "$HERE/../scripts/s5-env.sh"; export GH_TOKEN=$T GIT_LFS_SKIP_SMUDGE=1
if [ "$ENGINE" = old ]; then REF=$OLD_REF; else REF=$NEW_REF; fi
[[ "$REF" =~ ^[0-9a-f]{40}$ ]] || { echo "invalid ref"; exit 1; }
sudo mkdir -p "$S5"; sudo chown "$(id -u):$(id -g)" "$S5"
git init -q "$S5_REPO"; git -C "$S5_REPO" remote add origin "https://x-access-token:${T}@github.com/Kofi55533/siedler-sim-rs.git"
git -C "$S5_REPO" fetch -q --depth 1 origin "$REF"; git -C "$S5_REPO" checkout -q FETCH_HEAD
rustup toolchain install 1.99.0 --profile minimal >/dev/null 2>&1
mkdir -p "$S5/dl" "$S5_GAME"
for try in 1 2 3; do gh release download data-v2 -R Kofi55533/siedler-data -D "$S5/dl" -p 'game.tzst*' --clobber >/dev/null && break; sleep 20; done
cat "$S5"/dl/game.tzst.* | zstd -dcq | tar -xf - -C "$S5_GAME"; rm -r "$S5/dl"
gh api "repos/Kofi55533/siedler-data/contents/fast-parity/queues.tar.xz?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw" | tar -xJf - -C "$W/q"
echo "setup $SECONDS s"
cd "$S5_REPO"
cargo build -q --release --manifest-path crates/s5rl/Cargo.toml --bin s5rl_verify_queue > "$W/build.txt" 2>&1 || { echo "build failed"; grep -E '^error' "$W/build.txt" | cut -c1-160 | head; exit 1; }
BIN=crates/s5rl/target/release/s5rl_verify_queue; [ -x "$BIN" ] || BIN=target/release/s5rl_verify_queue
[ -x "$BIN" ] || { echo "no binary"; exit 1; }
echo "built $SECONDS s"
if [ "$ENGINE" != "$QUEUES" ]; then export S5RL_FOREIGN_QUEUE=1; fi
st=0
for mode in strict repair; do
  if [ $mode = repair ]; then export S5RL_REPAIR=1; fi
  n=${ENGINE}_${QUEUES}_s${SEAT}_$mode
  "$BIN" "$W/q/$QUEUES.json" "$W/q/${QUEUES}_s$SEAT.json" "$W/$n.json" "$(nproc)" > "$W/$n.log" 2>&1 || { echo "$n failed"; st=1; }
  for f in "$W/$n.json" "$W/$n.log"; do
    [ -f "$f" ] && xz -3 -c "$f" | openssl smime -encrypt -aes256 -binary -outform DER -out "$W/out/$(basename "$f").xz.cms" "$HERE/cert.pem"
  done
  echo "$mode done $SECONDS s"
done
exit $st
