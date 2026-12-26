#!/usr/bin/env bash
# One parity job: run.sh <kind> <seed0> <games>. Prints counts and test names only; game results leave the runner
# encrypted for cert.pem (this repository is public).
set -euo pipefail
KIND=$1 SEED=$2 GAMES=$3
HERE=$(cd "$(dirname "$0")" && pwd); W=$RUNNER_TEMP/w; mkdir -p "$W"
source "$HERE/../scripts/s5-env.sh"
export GH_TOKEN=$T GIT_LFS_SKIP_SMUDGE=1
PATCH=; [[ "$REF" == *+* ]] && { PATCH=${REF#*+}; REF=${REF%%+*}; }
[[ "$PATCH" =~ ^[a-z_]*$ ]] || { echo "invalid patch"; exit 1; }
[[ "$REF" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || { echo "invalid ref"; exit 1; }
t0=$(date +%s); took(){ echo "$1: $(( $(date +%s) - t0 )) s"; }

if [[ $KIND == s5clean || $KIND == s5rl ]]; then
  "$HERE/../scripts/s5-setup.sh" "$REF" 0
else
  sudo mkdir -p "$S5" && sudo chown "$(id -u):$(id -g)" "$S5"
  git init -q "$S5_REPO"; git -C "$S5_REPO" remote add origin "https://x-access-token:${T}@github.com/Kofi55533/siedler-sim-rs.git"
  git -C "$S5_REPO" fetch -q --depth 1 origin "$REF"; git -C "$S5_REPO" checkout -q FETCH_HEAD
  rustup toolchain install 1.99.0 --profile minimal >/dev/null 2>&1
fi
if [ -n "$PATCH" ]; then
  gh api "repos/Kofi55533/siedler-data/contents/fast-parity/$PATCH.patch?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw" > "$W/change.patch"
  git -C "$S5_REPO" apply "$W/change.patch"; echo "with $PATCH"
fi
echo "repo $(git -C "$S5_REPO" rev-parse --short HEAD) on $(nproc) cores"
if [[ $KIND == clean || $KIND == python || $KIND == ignored || $KIND == duel ]]; then
  mkdir -p "$S5/dl" "$S5_GAME"
  for try in 1 2 3; do gh release download data-v2 -R Kofi55533/siedler-data -D "$S5/dl" -p 'game.tzst*' --clobber >/dev/null && break; sleep 20; done
  cat "$S5"/dl/game.tzst.* | zstd -dcq | tar -xf - -C "$S5_GAME"; rm -r "$S5/dl"
fi
took setup

cd "$S5_REPO"
lib(){ cargo rustc -q --release --manifest-path "crates/$1/Cargo.toml" --lib --crate-type cdylib > "$W/build-$1.txt" 2>&1 \
  || { echo "build of $1 failed"; grep -E '^error' "$W/build-$1.txt" | head; exit 1; }
  find "crates/$1/target/release" target/release -maxdepth 1 -name "lib$1.so" -exec cp {} "$W/lib/" \; 2>/dev/null || true; [ -f "$W/lib/lib$1.so" ]; }
bundle(){ gh api "repos/Kofi55533/siedler-data/contents/fast-parity/bundle.tar.xz?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw" | tar -xJf - -C "$W"
  exports; }
exports(){ gh api "repos/Kofi55533/siedler-data/contents/fast-parity/exports.tar.xz?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw" | tar -xJf - -C "$W"; export S5PUFFER_EXPORTS=$W/exp
  # a rule that scenario.py of the tested commit sets and the stored scenario does not have yet
  if grep -q hq_queue_spread "$S5_REPO/python/s5puffer/scenario.py"; then
    sed -i -E 's/"hq_queue_ticks": ?11/"hq_queue_ticks": 10, "hq_queue_spread": 2/' "$W/exp/ws25w.json"
    grep -q hq_queue_spread "$W/exp/ws25w.json" || { echo "scenario not updated"; exit 1; }
  fi
  if grep -q camp_clips "$S5_REPO/tools/s5fast_calibrate.py"; then
    gh api "repos/Kofi55533/siedler-data/contents/fast-parity/camp_clips.json?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw" > "$W/clips.json"
    python3 - "$W/exp/ws25w.json" "$W/clips.json" <<'PY'
import json, sys
scenario, clips = (json.load(open(p)) for p in sys.argv[1:])
waiting = [p for p in scenario["workforce"]["workplaces"] if p.get("camp_wait")]
for p in waiting:
    p["camp_clips"] = clips[str(p["worker_type"])]
json.dump(scenario, open(sys.argv[1], "w"))
print("clips for", len(waiting), "workplaces")
PY
  fi; }
packages(){
  python3 -m venv "$W/venv"
  "$W/venv/bin/pip" -q install numpy torch --index-url https://download.pytorch.org/whl/cpu --extra-index-url https://pypi.org/simple > "$W/pip.txt" 2>&1 || { echo "pip failed"; exit 1; }
  bundle
}
tests(){ # name, command...: result lines and failing test names only
  local name=$1 st=0; shift
  "$@" > "$W/$name.txt" 2>&1 || st=$?
  grep -E '^test result|^Ran |^OK|^FAILED|^FAIL:|^ERROR:|^error(\[|:)|^test .*FAILED|^[0-9]+ duels: |^fights without|^    [a-z_0-9:]+$' "$W/$name.txt" | grep -v ' 0 passed; 0 failed' | cut -c1-160 | tail -40 || true
  awk '/^test result/{p+=$4;f+=$6;g+=$8}END{if(p+f+g)print "'"$name"': "p" passed, "f" failed, "g" ignored"}' "$W/$name.txt"
  echo "$name exit $st"; return $st
}
mkdir -p "$W/lib"
case $KIND in
  clean|fast)
    packages & lib s5fast; [ $KIND = fast ] || lib s5rl; wait $!; took build
    export OMP_NUM_THREADS=1 RAYON_NUM_THREADS=1 PYROOT=$S5_REPO
    cd "$W"; pids=()
    for k in 0 1 2 3; do
      s=$((SEED + k * GAMES))
      venv/bin/python warr.py $KIND lib bc1_bc.pt exp/ws25w.json 25 $s "$GAMES" "g$s.json" > "g$s.log" 2>&1 & pids+=($!)
    done
    st=0; for p in "${pids[@]}"; do wait "$p" || st=1; done
    grep -hoE '^[A-Za-z]*(Error|Exception)|panicked at' g*.log | sort | uniq -c || true
    mkdir -p "$W/out"
    for f in g*.json; do
      xz -3 -c "$f" | openssl smime -encrypt -aes256 -binary -outform DER -out "$W/out/${KIND}_${f#g}.xz.cms" "$HERE/cert.pem"
    done
    echo "$KIND: $(ls g*.json | wc -l) of 4 batches with $GAMES games"; took done; exit $st ;;
  duel) # every pair of the stored plans with GAMES seeds from SEED on, once in s5fast and twice in s5clean
    exports
    for f in duel_s0 duel_s1 ws41; do gh api "repos/Kofi55533/siedler-data/contents/fast-parity/$f.json.xz?ref=claude/focused-thompson-epgw88" -H "Accept: application/vnd.github.raw" | xz -dc > "$W/$f.json"; done
    python3 - "$W/ws41.json" "$W/clips.json" <<'PY'
import json, sys
scenario, clips = (json.load(open(p)) for p in sys.argv[1:])
for p in scenario["workforce"]["workplaces"]:
    if p.get("camp_wait"):
        p["camp_clips"] = clips[str(p["worker_type"])]
json.dump(scenario, open(sys.argv[1], "w"))
PY
    cargo build -q --release --manifest-path crates/s5rl/Cargo.toml --bin s5rl_verify_queue > "$W/build.txt" 2>&1 || { echo "build failed"; grep -E '^error' "$W/build.txt" | head; exit 1; }
    BIN=$(find "$PWD/crates/s5rl/target/release" "$PWD/target/release" -maxdepth 1 -name s5rl_verify_queue 2>/dev/null | head -1 || true)
    [ -x "$BIN" ] || { echo "no binary"; exit 1; }; took build
    mkdir -p "$W/d" "$W/out"; st=0
    for s in $(seq "$SEED" $((SEED + GAMES - 1))); do for p in $(seq 0 35); do echo "$p $s"; done; done | xargs -P"$(nproc)" -L1 sh -c \
      '"$1" --duel --scenario "$2/ws41.json" --seat0 "$2/duel_s0.json" --seat1 "$2/duel_s1.json" --out "$2/d/$3_$4.json" --all 1 --lates 4 --seeds 1 --first-seed "$4" --only "$3" --threads 1 --replay adaptive --clean-runs 2 > "$2/d/$3_$4.log" 2>&1' _ "$BIN" "$W" || st=1
    grep -hoE 'panicked at' "$W"/d/*.log | sort | uniq -c || true
    tar -cJf - -C "$W/d" . | openssl smime -encrypt -aes256 -binary -outform DER -out "$W/out/duel_$SEED.tar.xz.cms" "$HERE/cert.pem"
    echo "duel: $(ls "$W"/d/*.json | wc -l) of $((36 * GAMES)) pairs"; took done; exit $st ;;
  s5fast)
    exports; python3 -m venv "$W/venv"; "$W/venv/bin/pip" -q install numpy > "$W/pip.txt" 2>&1; export PATH="$W/venv/bin:$PATH"
    tests s5fast cargo test --release --manifest-path crates/s5fast/Cargo.toml ;;
  s5clean|s5rl)
    tests "$KIND" cargo test --release --manifest-path "crates/$KIND/Cargo.toml" ;;
  ignored)
    bundle; export S5FAST_COMBAT_SCENARIO=$W/exp/ws25w.json S5_WS_SCENARIO=$W/exp/ws25w.json st=0
    for t in fast_combat rare_actions wintersturm_1v1; do
      tests $t cargo test --release --manifest-path crates/s5rl/Cargo.toml --test $t -- --ignored --nocapture --skip tick0_pregame_forbidden_rules_and_enemy_starts_parity_no_fow_leak || st=1
    done
    mkdir -p "$W/out"; grep -E ': fast |: undecided|duels: |without an end' "$W/fast_combat.txt" | xz | openssl smime -encrypt -aes256 -binary -outform DER -out "$W/out/combat.xz.cms" "$HERE/cert.pem"
    took done; exit $st ;;
  python)
    packages; lib s5fast; lib s5rl; mkdir -p crates/s5fast/target/release crates/s5rl/target/release
    cp -n "$W/lib/libs5fast.so" crates/s5fast/target/release/; cp -n "$W/lib/libs5rl.so" crates/s5rl/target/release/
    export S5PUFFER_TEST_SCENARIO=$W/exp/ws25w.json; st=0
    for t in test_obs_compact test_pipeline test_fidelity_parity; do tests $t "$W/venv/bin/python" -m unittest "python.s5puffer.$t" || st=1; done
    took done; exit $st ;;
esac
took done
