"""results.jsonl 로 그림 한 장을 만든다. 사용법: plot.py docs/results/results.jsonl docs/results/chart.png"""
import json
import statistics as st
import sys
from collections import defaultdict

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

plt.rcParams["font.family"] = ["Apple SD Gothic Neo", "sans-serif"]
plt.rcParams["axes.unicode_minus"] = False
TS, MPS, INK, SUB, GRID = "#257de0", "#f47230", "#191919", "#666666", "#e6e6e6"

runs = defaultdict(list)
for line in open(sys.argv[1]):
    d = json.loads(line)
    runs[(d["profile"], d["n"], d["mode"], d["rep"])].append(d)
cond = defaultdict(lambda: {"tput": [], "p99": []})
for (profile, n, mode, _), cs in runs.items():
    cond[(profile, n, mode)]["tput"].append(sum(c["per_sec"] for c in cs))
    cond[(profile, n, mode)]["p99"].append(max(c["p99_ms"] for c in cs))


def panel(ax, profile, key, ns, title, unit, fmt):
    w = 0.36
    for j, (mode, color, label) in enumerate((("timeslice", TS, "time-slicing"), ("mps", MPS, "MPS"))):
        vals = [st.median(cond[(profile, n, mode)][key]) for n in ns]
        xs = [i + (j - 0.5) * (w + 0.03) for i in range(len(ns))]
        ax.bar(xs, vals, w, color=color, label=label, zorder=2)
        for x, v in zip(xs, vals):
            ax.text(x, v, fmt.format(v), ha="center", va="bottom", fontsize=9, color=INK)
    ax.set_xticks(range(len(ns)), [f"{n}개" for n in ns])
    ax.set_title(title, loc="left", fontsize=11.5, color=INK, pad=12, fontweight="bold")
    ax.set_ylabel(unit, color=SUB, fontsize=9.5)
    ax.set_xlabel("클라이언트 수", color=SUB, fontsize=9.5)
    ax.grid(axis="y", color=GRID, linewidth=0.8, zorder=0)
    ax.tick_params(colors=SUB, length=0, labelsize=9.5)
    for s in ("top", "right", "left"):
        ax.spines[s].set_visible(False)
    ax.spines["bottom"].set_color("#bbbbbb")
    ax.margins(y=0.14)


fig, axes = plt.subplots(1, 3, figsize=(13, 4.3), dpi=200)
panel(axes[0], "saturate-small", "tput", [1, 2, 4, 8], "작은 연산을 쉬지 않고: 처리량", "요청/초", "{:.0f}")
panel(axes[1], "saturate-large", "tput", [1, 2, 4, 8], "큰 연산을 쉬지 않고: 처리량", "요청/초", "{:.0f}")
panel(axes[2], "paced-large", "p99", [1, 2, 4], "초당 10번씩 보낼 때: p99 지연", "ms (낮을수록 좋음)", "{:.1f}")
axes[0].legend(frameon=False, fontsize=9.5, loc="upper left", ncol=2, bbox_to_anchor=(0, 1.0))
fig.text(0.008, 0.012, "RTX A5000 한 장, 조건마다 15초씩 3번 돌린 중앙값. 세 번째 그림에서 8개는 용량 초과라 뺐다(두 방식 모두 6초 이상).",
         fontsize=8.5, color=SUB)
fig.tight_layout(rect=(0, 0.045, 1, 1), w_pad=3)
fig.savefig(sys.argv[2], facecolor="white")
