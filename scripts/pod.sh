#!/usr/bin/env bash
# 실험용 파드 YAML 을 만든다. 사용법: pod.sh <mode: timeslice|mps> <클라이언트 수> <workload>
# 클라이언트마다 컨테이너 하나. 모두 같은 ResourceClaim 으로 GPU 한 장을 함께 쓴다.
# mps 모드에서는 MPS 데몬 컨테이너를 하나 더 두고, 데몬과 통신하는 디렉터리를 emptyDir 로 함께 본다.
set -euo pipefail
MODE="$1"; N="$2"; WORKLOAD="$3"
IMAGE="${IMAGE:-cupy/cupy:v13.4.1}"

cat <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: bench
  labels: { app: bench }
spec:
  restartPolicy: Never
  terminationGracePeriodSeconds: 2
  resourceClaims: [{ name: gpu, resourceClaimName: gpu }]
  volumes:
    - { name: sync, emptyDir: {} }
    - { name: mps, emptyDir: {} }
    - { name: bench, configMap: { name: bench } }
  containers:
YAML

if [[ "$MODE" == "mps" ]]; then
cat <<YAML
    - name: mps
      image: $IMAGE
      command: ["nvidia-cuda-mps-control", "-f"]
      env:
        - { name: CUDA_MPS_PIPE_DIRECTORY, value: /mps/pipe }
        - { name: CUDA_MPS_LOG_DIRECTORY, value: /mps/log }
      resources: { claims: [{ name: gpu }] }
      volumeMounts: [{ name: mps, mountPath: /mps }]
YAML
fi

for i in $(seq 0 $((N - 1))); do
cat <<YAML
    - name: c$i
      image: $IMAGE
YAML
if [[ "$MODE" == "mps" ]]; then
cat <<YAML
      command: ["bash", "-c", "until [ -e /mps/pipe/control ]; do sleep 0.2; done; exec python3 -u /bench/client.py"]
YAML
else
cat <<YAML
      command: ["python3", "-u", "/bench/client.py"]
YAML
fi
cat <<YAML
      env:
        - { name: CLIENT_ID, value: "$i" }
        - { name: WORKLOAD, value: "$WORKLOAD" }
        - { name: SIZE, value: "${SIZE:-512}" }
        - { name: LAYERS, value: "${LAYERS:-16}" }
        - { name: RATE, value: "${RATE:-30}" }
        - { name: DURATION, value: "${DURATION:-20}" }
YAML
[[ "$MODE" == "mps" ]] && echo '        - { name: CUDA_MPS_PIPE_DIRECTORY, value: /mps/pipe }'
cat <<YAML
      resources: { claims: [{ name: gpu }] }
      volumeMounts:
        - { name: sync, mountPath: /sync }
        - { name: mps, mountPath: /mps }
        - { name: bench, mountPath: /bench }
YAML
done
