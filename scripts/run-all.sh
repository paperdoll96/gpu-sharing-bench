#!/usr/bin/env bash
# 모든 조건을 돌려 docs/results/results.jsonl 에 쌓는다. 조건마다 REPS 번 반복한다.
set -uo pipefail
cd "$(dirname "$0")/.."
OUT="${OUT:-docs/results/results.jsonl}"; REPS="${REPS:-3}"
: > "$OUT"
export DURATION=15
# 프로필: 이름 workload SIZE LAYERS RATE
profiles=(
  "saturate-small saturate 512 16 0"
  "saturate-large saturate 2048 16 0"
  "paced-large paced 2048 16 10"
)
for rep in $(seq 1 "$REPS"); do
  for prof in "${profiles[@]}"; do
    read -r name workload size layers rate <<<"$prof"
    for n in 1 2 4 8; do
      for mode in timeslice mps; do
        echo "$(date +%T) rep=$rep $name n=$n $mode" >&2
        PROFILE="$name" REP="$rep" SIZE="$size" LAYERS="$layers" RATE="$rate" \
          ./scripts/run-one.sh "$mode" "$n" "$workload" >> "$OUT" || echo "실패: rep=$rep $name n=$n $mode" >&2
      done
    done
  done
done
echo "$(date +%T) done" >&2
