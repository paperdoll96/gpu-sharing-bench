"""results.jsonl 을 조건별 표(Markdown)로 줄인다. 사용법: summarize.py docs/results/results.jsonl

한 번의 실행에서: 처리량은 클라이언트 합, p50 은 클라이언트들의 중앙값, p99 는 클라이언트 중 가장 나쁜 값.
반복 실행끼리는 중앙값을 쓰고 처리량에는 최소~최대를 함께 적는다.
"""
import json
import statistics as st
import sys
from collections import defaultdict

runs = defaultdict(list)
for line in open(sys.argv[1]):
    d = json.loads(line)
    runs[(d["profile"], d["n"], d["mode"], d["rep"])].append(d)

cond = defaultdict(list)
for (profile, n, mode, _), cs in runs.items():
    if len(cs) != n:
        continue   # 클라이언트 결과가 빠진 실행은 버린다
    cond[(profile, n, mode)].append({
        "tput": sum(c["per_sec"] for c in cs),
        "p50": st.median(c["p50_ms"] for c in cs),
        "p99": max(c["p99_ms"] for c in cs),
        "util": cs[0]["gpu_util"],
        "procs": cs[0]["gpu_procs"],
    })


def med(rows, key):
    return st.median(r[key] for r in rows)


for profile in sorted({k[0] for k in cond}):
    print(f"\n### {profile}\n")
    print("| 클라이언트 | time-slicing 처리량(/s) | MPS 처리량(/s) | 차이 | time-slicing p50 / p99 (ms) | MPS p50 / p99 (ms) | GPU 사용률 ts / MPS |")
    print("|---:|---:|---:|---:|---:|---:|---:|")
    for n in sorted({k[1] for k in cond if k[0] == profile}):
        ts, mps = cond.get((profile, n, "timeslice")), cond.get((profile, n, "mps"))
        if not ts or not mps:
            continue
        a, b = med(ts, "tput"), med(mps, "tput")
        rng = lambda rows: f"{min(r['tput'] for r in rows):.0f}~{max(r['tput'] for r in rows):.0f}"
        print(f"| {n} | {a:.0f} ({rng(ts)}) | {b:.0f} ({rng(mps)}) | {(b / a - 1) * 100:+.0f}% | "
              f"{med(ts, 'p50'):.1f} / {med(ts, 'p99'):.1f} | {med(mps, 'p50'):.1f} / {med(mps, 'p99'):.1f} | "
              f"{med(ts, 'util'):.0f}% / {med(mps, 'util'):.0f}% |")

bad = [k for k, rows in cond.items() if k[2] == "mps" and any("mps-server" not in r["procs"] for r in rows)]
print(f"\n실행 수: {len(runs)}, MPS 조건인데 MPS 서버가 안 보인 조건: {len(bad)}")
