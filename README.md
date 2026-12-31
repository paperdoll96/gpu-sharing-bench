# gpu-sharing-bench

GPU 한 장을 여러 컨테이너가 나눠 쓸 때, 기본 방식(time-slicing)과 NVIDIA MPS가 얼마나 다른지 쿠버네티스 파드 안에서 직접 잰 기록입니다.

업무에서 "MPS를 쓰면 카메라를 더 넣을 수 있다"는 이야기가 나왔습니다. 어떤 조건에서 그 말이 맞고 어떤 조건에서 아닌지, 그리고 MPS가 고장 나면 무슨 일이 생기는지를 개인 환경에서 확인해 봤습니다.

## 결과 요약

RTX A5000 한 장에서 조건마다 15초씩 3번 돌린 중앙값입니다. 전체 표는 [`docs/results/summary.md`](docs/results/summary.md), 원본은 [`docs/results/results.jsonl`](docs/results/results.jsonl)에 있습니다.

![클라이언트 수별 처리량과 지연](docs/results/chart.png)

**1. 작은 연산을 많이 보낼 때는 MPS가 약 21% 더 처리했습니다.** (요청 하나가 약 1ms, 쉬지 않고 보냄)

| 클라이언트 | time-slicing (요청/초) | MPS (요청/초) | 차이 |
|---:|---:|---:|---:|
| 1 | 1028 | 1042 | +1% |
| 2 | 1623 | 1985 | +22% |
| 4 | 1891 | 2294 | +21% |
| 8 | 1889 | 2292 | +21% |

**2. 큰 연산으로 GPU가 이미 꽉 찼을 때는 차이가 없었습니다.** (요청 하나가 약 16ms)

| 클라이언트 | time-slicing (요청/초) | MPS (요청/초) | 차이 |
|---:|---:|---:|---:|
| 1 | 62 | 61 | 0% |
| 2 | 58 | 56 | -3% |
| 4 | 58 | 59 | +2% |
| 8 | 58 | 60 | +3% |

**3. 카메라처럼 정해진 간격으로 보낼 때는, 여유가 조금 남은 구간에서 지연이 줄었습니다.** (클라이언트마다 초당 10번, 요청 하나가 약 14ms)

| 클라이언트 | GPU 사용률 | time-slicing p50 / p99 (ms) | MPS p50 / p99 (ms) |
|---:|---:|---:|---:|
| 1 | 14% | 14.2 / 14.6 | 14.0 / 14.4 |
| 2 | 28% | 19.0 / 19.5 | 20.7 / 21.7 |
| 4 | 60% | 23.4 / 27.9 | 16.4 / 18.0 |
| 8 | 100% | 3969 / 6750 | 3756 / 6403 |

클라이언트 4개에서 p99가 27.9ms에서 18.0ms로 줄었습니다. 2개에서는 MPS가 오히려 조금 느렸습니다. 8개는 GPU가 감당할 수 있는 양(초당 약 60번)을 넘겨서, 어느 방식이든 요청이 계속 밀려 지연이 초 단위로 늘어났습니다. **MPS는 용량을 넘긴 상황을 구해 주지 않습니다.**

## MPS가 고장 나면

[`docs/results/failure-modes.txt`](docs/results/failure-modes.txt)에 출력이 있습니다.

- **실행 중에 MPS 서버 프로세스가 죽으면 클라이언트도 전부 죽습니다.** 두 클라이언트 모두 `cudaErrorMpsRpcFailure`를 내고 종료 코드 1로 끝났습니다. time-slicing에서는 한 프로세스가 죽어도 다른 프로세스에 영향이 없는 것과 다릅니다.
- **데몬이 떠 있지 않으면 오류 없이 MPS 없이 돕니다.** `CUDA_MPS_PIPE_DIRECTORY`만 설정하고 데몬을 띄우지 않았더니, 클라이언트는 아무 경고 없이 GPU를 직접 썼습니다. MPS가 걸렸는지는 `nvidia-smi`에 `nvidia-cuda-mps-server`가 보이는지로 확인해야 합니다. 이 저장소의 측정 스크립트는 매 실행마다 이것을 기록하고, MPS 조건 36회 모두에서 서버가 보였습니다.

두 번째 때문에 시작 순서가 중요합니다. 여기서는 클라이언트 컨테이너가 데몬의 제어 파이프(`/mps/pipe/control`)가 생길 때까지 기다린 뒤 시작합니다.

## 파드 구성

클라이언트마다 컨테이너 하나, 모두 한 파드 안에서 같은 ResourceClaim으로 GPU 한 장을 함께 씁니다. MPS 조건에서는 데몬 컨테이너를 하나 더 두고 `emptyDir` 하나로 파이프 디렉터리를 함께 봅니다(`scripts/pod.sh`).

```mermaid
flowchart TB
  subgraph POD["파드 하나"]
    direction TB
    MPS["mps 컨테이너<br/>nvidia-cuda-mps-control<br/>(MPS 조건에서만)"]
    C0["c0<br/>client.py"]
    C1["c1<br/>client.py"]
    CN["... c7<br/>client.py"]
    PIPE[("emptyDir /mps<br/>데몬과 통신하는 파이프")]
    C0 --- PIPE
    C1 --- PIPE
    CN --- PIPE
    PIPE --- MPS
  end
  GPU["GPU 1장<br/>ResourceClaim 하나를 모든 컨테이너가 함께 사용"]
  MPS ==> GPU
  C0 -. "time-slicing 조건에서는<br/>각자 직접" .-> GPU
```

이 구성에서는 `/dev/shm`을 따로 공유하지 않아도 MPS가 동작했습니다.

## 측정 방법

- 요청 하나는 행렬 곱 16번이고, 끝에 결과 값 하나를 받아 와 GPU 작업이 끝난 것을 확인합니다. 작은 요청은 512×512, 큰 요청은 2048×2048 행렬입니다.
- 모든 클라이언트가 준비를 마치면 같은 시각에 시작하고, 처음 3초는 버립니다.
- 간격을 두고 보내는 조건의 지연은 "보내기로 한 시각"부터 잽니다. 앞 요청에 밀려 늦게 시작한 시간도 포함됩니다.
- 한 번의 실행에서 p50은 클라이언트들의 중앙값, p99는 클라이언트 중 가장 나쁜 값입니다.

## 한계

- **부하는 행렬 곱입니다.** 실제 추론 모델(TensorRT 등)이 아니고, 영상 디코딩(NVDEC)도 없습니다. "작은 연산이 많으면 MPS가 유리하다"는 경향은 볼 수 있지만, 특정 모델에서 몇 %가 나올지는 그 모델로 재야 합니다.
- **장비 한 대입니다.** RTX A5000 24GB, 드라이버 580.196.07. 같은 서버의 다른 GPU에서는 별개의 워크로드가 돌고 있었고 CPU 12코어를 함께 썼습니다.
- **MPS 기본 설정만 썼습니다.** 클라이언트별 메모리 제한이나 연산 비율 제한은 다루지 않았습니다.
- **고장 실험에서 죽인 것은 MPS 서버 프로세스입니다.** 제어 데몬은 컨테이너의 1번 프로세스라 컨테이너 안에서 강제 종료되지 않았습니다.

## 직접 해 보기

NVIDIA DRA 드라이버가 설치된 클러스터의 GPU 노드에서 실행합니다(`kubectl`과 `nvidia-smi`를 함께 씁니다).

```bash
kubectl create namespace lab
kubectl -n lab apply -f gpu-claim.yaml

./scripts/run-one.sh mps 4 saturate      # 한 조건만
./scripts/run-all.sh                     # 전체 72회, 약 35분
python3 scripts/summarize.py docs/results/results.jsonl
python3 scripts/plot.py docs/results/results.jsonl docs/results/chart.png   # matplotlib 필요
./scripts/failure-modes.sh               # 고장 두 가지
```

## 실험한 버전

Kubernetes v1.35.2, NVIDIA DRA 드라이버 v0.4.1, 드라이버 580.196.07, `cupy/cupy:v13.4.1` (2026-12-30 ~ 31)
