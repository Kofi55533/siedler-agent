#!/usr/bin/env bash
# duel.sh build | round <n> <island> | final: one job of evo-duel.yml. Logs counts and timings only. Everything handed
# from job to job is encrypted with a key from the private data repository, the results with cert.pem.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); W=$RUNNER_TEMP/w; mkdir -p "$W/in" "$W/out" "$W/run"
set -a; source "$HERE/duel.env"; set +a
export GH_TOKEN=$T
data() { gh api "repos/Kofi55533/siedler-data/contents/fast-parity/$1?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw"; }
data pool.key > "$W/key"
seal() { xz -T0 -3 -c "$1" | openssl enc -aes-256-cbc -pbkdf2 -pass "file:$W/key" -out "$2"; }
unseal() { openssl enc -d -aes-256-cbc -pbkdf2 -pass "file:$W/key" -in "$1" | xz -dc; }
if [ "$1" = build ]; then
  [[ "$REF" =~ ^[0-9a-f]{40}$ ]] || { echo "invalid ref"; exit 1; }
  git init -q "$W/src"; git -C "$W/src" remote add origin "https://x-access-token:${T}@github.com/Kofi55533/siedler-sim-rs.git"
  GIT_LFS_SKIP_SMUDGE=1 git -C "$W/src" fetch -q --depth 1 origin "$REF"; GIT_LFS_SKIP_SMUDGE=1 git -C "$W/src" checkout -q FETCH_HEAD
  rustup toolchain install 1.99.0 --profile minimal >/dev/null 2>&1
  cd "$W/src"
  cargo build -q --release --manifest-path crates/s5fast/Cargo.toml --bin s5fast_evo_duel > "$W/build.txt" 2>&1 || { echo "build failed"; grep -E '^error' "$W/build.txt" | cut -c1-160 | head; exit 1; }
  BIN=crates/s5fast/target/release/s5fast_evo_duel; [ -x "$BIN" ] || BIN=target/release/s5fast_evo_duel
  seal "$BIN" "$W/out/bin.enc"; echo "built $SECONDS s"
  exit 0
fi
unseal "$W/in/bin.enc" > "$W/duel"; chmod +x "$W/duel"
data "$SCENARIO" | xz -dc > "$W/scenario.json"
N=${2:-0} I=${3:-0}
if [ "$1" = round ] && [ "$N" = 1 ]; then
  for s in 0 1; do data "start_s$s.json.xz" | xz -dc > "$W/in/start$s.json"; done
else
  for f in "$W"/in/i*_p?.enc; do unseal "$f" > "${f%.enc}.json"; done
fi
# The island's own plans and the best MIGRANTS of every other island; in round 1 from the start files, which hold a list
# of plans for each island.
python3 -I - "$W/in" "$W/run" "$1" "$N" "$I" "$MIGRANTS" <<'P'
import glob, json, re, sys
src, dst, mode, n, island = sys.argv[1:6]
migrants = int(sys.argv[6])
for s in (0, 1):
    if mode == 'round' and n == '1':
        islands = json.load(open(f'{src}/start{s}.json'))
    else:
        islands = {re.search(r'/i(\d+)_', f)[1]: json.load(open(f)) for f in sorted(glob.glob(f'{src}/i*_p{s}.json'))}
    plans = []
    for i, rows in islands.items():
        plans += rows if mode == 'round' and i == island else rows[:12 if mode == 'final' else migrants]
    json.dump(plans, open(f'{dst}/import{s}.json', 'w'))
    print(f'seat {s}: {len(plans)} plans in')
P
echo "setup $SECONDS s"
if [ "$1" = final ]; then ARGS="$FINAL --minutes $FINAL_MINUTES"; else ARGS="$SEARCH --minutes $MINUTES"; [ $((I % 2)) = 1 ] || ARGS="$ARGS $SEARCH_EVEN"; fi
"$W/duel" --scenario "$W/scenario.json" --out "$W/run" --threads "$(nproc)" --seed "$((N * 100 + I + 1))" $ARGS \
  --import0 "$W/run/import0.json" --import1 "$W/run/import1.json" > "$W/run/log.txt" 2>&1 || { echo "search failed"; exit 1; }
echo "done $SECONDS s: $(grep -oE 'duels=[0-9]+' "$W/run/log.txt" | tail -1)"
if [ "$1" = round ]; then for s in 0 1; do seal "$W/run/plans$s.json" "$W/out/i${I}_p$s.enc"; done; fi
mkdir "$W/res"
( cd "$W/run"; [ "$1" = final ] || rm -f plans?.json; rm -f import?.json; tar -cJf - . ) | openssl smime -encrypt -aes256 -binary -outform DER -out "$W/res/${1}_${N}_$I.tar.xz.cms" "$HERE/cert.pem"
