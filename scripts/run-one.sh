#!/usr/bin/env bash
# 한 조건을 한 번 돌리고 클라이언트별 결과를 JSON 줄로 낸다. 사용법: run-one.sh <mode> <N> <workload>
# GPU 가 달린 노드에서 실행한다(중간에 nvidia-smi 로 GPU 를 쓰는 프로세스를 확인한다).
set -uo pipefail
cd "$(dirname "$0")/.."
NS="${NS:-lab}"; MODE="$1"; N="$2"; WORKLOAD="$3"
k() { kubectl -n "$NS" "$@"; }

k delete pod bench --ignore-not-found --wait=true >/dev/null 2>&1
k create configmap bench --from-file=bench/ --dry-run=client -o yaml | k apply -f - >/dev/null 2>&1
./scripts/pod.sh "$MODE" "$N" "$WORKLOAD" | k apply -f - >/dev/null

# 모든 클라이언트가 준비를 마치면 2초 뒤에 함께 시작시킨다.
for _ in $(seq 1 600); do
  ready=$(k exec bench -c c0 -- sh -c 'ls /sync 2>/dev/null | grep -c ready' 2>/dev/null)
  [[ "${ready:-0}" -ge "$N" ]] && break; sleep 0.5
done
[[ "${ready:-0}" -ge "$N" ]] || { echo "클라이언트 준비 실패 ($ready/$N)" >&2; k get pod bench >&2; exit 1; }
k exec bench -c c0 -- python3 -c 'import time,os;open("/sync/go.tmp","w").write(str(time.time()+2));os.rename("/sync/go.tmp","/sync/go")'

# 측정 중간에 GPU 를 쓰는 프로세스 이름을 적어 둔다. MPS 가 실제로 걸렸으면 nvidia-cuda-mps-server 가 보인다.
sleep 10
procs=$(nvidia-smi --query-compute-apps=process_name --format=csv,noheader -i "${GPU_INDEX:-0}" | sort | uniq -c | awk '{printf "%s%s x%s", sep, $2, $1; sep=", "}')
util=$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits -i "${GPU_INDEX:-0}")

for i in $(seq 0 $((N - 1))); do
  for _ in $(seq 1 240); do
    [[ -n "$(k get pod bench -o jsonpath="{.status.containerStatuses[?(@.name=='c$i')].state.terminated.reason}")" ]] && break; sleep 0.5
  done
  k logs bench -c "c$i" | tail -1 | python3 -c "
import json,sys
d=json.loads(sys.stdin.read()); d.update(mode='$MODE', n=$N, profile='${PROFILE:-}', rep=${REP:-0}, gpu_procs='$procs', gpu_util=$util); print(json.dumps(d))"
done
k delete pod bench --wait=true >/dev/null 2>&1
