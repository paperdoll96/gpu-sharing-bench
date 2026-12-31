"""GPU 를 나눠 쓰는 클라이언트 하나. 요청 하나는 작은 행렬 곱 여러 번이고, 끝에 결과를 받아 와 동기화한다.

WORKLOAD=saturate  쉬지 않고 요청을 보낸다. 처리량을 본다.
WORKLOAD=paced     초당 RATE 번, 정해진 시각에 요청을 보낸다. 카메라 한 대를 흉내 낸 것이고 지연을 본다.
                   지연은 "보내기로 한 시각"부터 잰다. 밀려서 늦게 시작한 시간도 포함된다.

모든 클라이언트는 /sync/go 에 적힌 시각에 함께 시작한다.
"""
import json
import os
import random
import time

import cupy as cp

ID = os.environ["CLIENT_ID"]
WORKLOAD = os.environ.get("WORKLOAD", "saturate")
SIZE = int(os.environ.get("SIZE", "512"))
LAYERS = int(os.environ.get("LAYERS", "16"))
WARMUP = float(os.environ.get("WARMUP", "3"))
DURATION = float(os.environ.get("DURATION", "20"))
RATE = float(os.environ.get("RATE", "30"))

a = cp.random.rand(SIZE, SIZE, dtype=cp.float32) / SIZE


def request():
    x = a
    for _ in range(LAYERS):
        x = cp.matmul(x, a)
    return float(x[0, 0])   # 결과를 받아 와야 GPU 작업이 끝난 것이다


def pct(sorted_ms, p):
    return round(sorted_ms[min(len(sorted_ms) - 1, int(len(sorted_ms) * p))], 3)


for _ in range(20):
    request()
open(f"/sync/ready-{ID}", "w").close()
while not os.path.exists("/sync/go"):
    time.sleep(0.01)
start = float(open("/sync/go").read())
time.sleep(max(0.0, start - time.time()))

lat = []
measure_from = start + WARMUP
end = measure_from + DURATION
if WORKLOAD == "saturate":
    while True:
        t = time.time()
        if t >= end:
            break
        request()
        if t >= measure_from:
            lat.append((time.time() - t) * 1000)
else:
    period = 1.0 / RATE
    due = start + random.random() * period
    while due < end:
        wait = due - time.time()
        if wait > 0:
            time.sleep(wait)
        request()
        if due >= measure_from:
            lat.append((time.time() - due) * 1000)
        due += period

lat.sort()
print(json.dumps({
    "id": ID, "workload": WORKLOAD, "count": len(lat),
    "per_sec": round(len(lat) / DURATION, 2),
    "mean_ms": round(sum(lat) / len(lat), 3),
    "p50_ms": pct(lat, 0.50), "p95_ms": pct(lat, 0.95), "p99_ms": pct(lat, 0.99),
}), flush=True)
