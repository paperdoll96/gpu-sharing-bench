#!/usr/bin/env bash
# MPS 를 쓸 때 생기는 두 가지 고장을 직접 확인한다.
#   A. 클라이언트가 도는 중에 MPS 서버 프로세스가 죽으면?
#   B. MPS 를 쓰도록 설정했는데 데몬이 떠 있지 않으면?
set -uo pipefail
cd "$(dirname "$0")/.."
NS="${NS:-lab}"; k() { kubectl -n "$NS" "$@"; }
state() { k get pod bench -o jsonpath='{range .status.containerStatuses[*]}{.name}{"\t"}{.state.terminated.reason}{.state.running.startedAt}{"\texit="}{.state.terminated.exitCode}{"\n"}{end}'; }
k create configmap bench --from-file=bench/ --dry-run=client -o yaml | k apply -f - >/dev/null 2>&1

echo "##### A. 실행 중에 MPS 서버 프로세스를 죽인다"
k delete pod bench --ignore-not-found --wait=true >/dev/null 2>&1
DURATION=40 ./scripts/pod.sh mps 2 saturate | k apply -f - >/dev/null
for _ in $(seq 1 240); do [[ "$(k exec bench -c c0 -- sh -c 'ls /sync | grep -c ready' 2>/dev/null)" == 2 ]] && break; sleep 0.5; done
k exec bench -c c0 -- python3 -c 'import time,os;open("/sync/go.tmp","w").write(str(time.time()+1));os.rename("/sync/go.tmp","/sync/go")'
sleep 8
echo "-- 죽이기 전 GPU 프로세스: $(nvidia-smi --query-compute-apps=process_name --format=csv,noheader -i 0 | sort | uniq -c | xargs)"
k exec bench -c mps -- sh -c 'kill -9 $(pidof nvidia-cuda-mps-server) $(pidof nvidia-cuda-mps-control)'
sleep 10
echo "-- 10초 뒤 컨테이너 상태"; state
echo "-- 클라이언트 c0 의 마지막 출력"; k logs bench -c c0 2>&1 | tail -3 | cut -c1-220

echo; echo "##### B. 데몬 없이 CUDA_MPS_PIPE_DIRECTORY 만 설정한다"
k delete pod bench --wait=true >/dev/null 2>&1
DURATION=10 ./scripts/pod.sh mps 1 saturate \
  | sed -e 's|command: \["nvidia-cuda-mps-control", "-f"\]|command: ["sleep", "infinity"]|' \
        -e 's|until \[ -e /mps/pipe/control \]; do sleep 0.2; done; ||' | k apply -f - >/dev/null
sleep 25
echo "-- 25초 뒤 컨테이너 상태"; state
echo "-- 클라이언트가 준비를 마쳤는가: $(k exec bench -c c0 -- sh -c 'ls /sync | grep -c ready' 2>/dev/null) (1 이면 GPU 초기화와 워밍업을 끝낸 것)"
echo "-- GPU 프로세스: $(nvidia-smi --query-compute-apps=process_name --format=csv,noheader -i 0 | sort | uniq -c | xargs)"
echo "-- 클라이언트 c0 의 출력"; k logs bench -c c0 2>&1 | tail -4 | cut -c1-220
k delete pod bench --wait=true >/dev/null 2>&1
