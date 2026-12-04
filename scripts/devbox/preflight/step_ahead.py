#!/usr/bin/env python3
"""「区切りの直後の 1 枚」の事前検証: 5枚の依頼の材料に step_ahead を入れた時に、本物の Claude が、区切りが近いスキルを使って
次のスキルが新しく要る問題を5枚の中に入れるかを見る。

Dev Box で動かす: python3 scripts/devbox/preflight/step_ahead.py <model> <step_ahead ありの回数> <なしの回数>
API キーは $DEVBOX_ANTHROPIC_KEY_FILE から読み、表示しない。

アプリと同じもの: 指示文(timeline_shared.md・timeline_instructions.md)、出力の形(timeline_batch.json)、材料の欄の名前。
アプリと違うもの: 基本指示(base_instructions.md)と道具の説明は付けない。今日の記録と材料は、二次関数の決まった例。
"""
import json, os, pathlib, sys, time, urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[3]
PROMPTS = ROOT / "strius/Resources/Prompts"
RATES = {"claude-sonnet-5-5": (2, 10), "claude-haiku-5-5": (0.10, 0.50), "claude-opus-5-5": (4, 20)}

SKILLS = [
    ("quad.expand", "展開", "定着", 9, True),
    ("quad.vertex_form", "平方完成", "練習中", 4, False),
    ("quad.axis_vs_range", "軸と範囲の位置", "練習中", 0, False),
    ("quad.case_split", "場合分け", "練習中", 0, False),
    ("quad.min_moving_range", "範囲が動くときの最小値", "練習中", 0, False),
]
NEAR = "quad.vertex_form"
NEXT = ["quad.min_moving_range", "quad.axis_vs_range", "quad.case_split"]

LOG = """## 今の単元
- 二次関数(unit-quad)
  - 小単元: 頂点の座標が求められる(sub-vertex)
  - 小単元: 最大値・最小値が求められる(sub-minmax)
## この単元のスキル
""" + "\n".join(f"- {name}({sid})" for sid, name, _, _, _ in SKILLS) + """
## スキルの前提
- 平方完成(quad.vertex_form)の前提: 展開(quad.expand)
- 範囲が動くときの最小値(quad.min_moving_range)の前提: 平方完成(quad.vertex_form)・軸と範囲の位置(quad.axis_vs_range)・場合分け(quad.case_split)
## 10:02 答案 a1(カード c1)
問題: 平方完成しなさい。 $y = x^2 - 6x + 4$(解いて撮る・段 2)
正しい答え: $y = (x - 3)^2 - 5$
結果: 正解・48秒
スキル: 平方完成(quad.vertex_form) ○
## 10:04 答案 a2(カード c2)
問題: 平方完成しなさい。 $y = 2x^2 + 8x + 1$(解いて撮る・段 2)
正しい答え: $y = 2(x + 2)^2 - 7$
結果: 正解・61秒
スキル: 平方完成(quad.vertex_form) ○
## 10:06 答案 a3(カード c3)
問題: 頂点の座標を求めなさい。 $y = -x^2 + 4x + 2$(解いて撮る・段 2)
正しい答え: $(2, 6)$
結果: 正解・55秒
スキル: 平方完成(quad.vertex_form) ○
## 10:09 答案 a4(カード c4)
問題: 頂点の座標を求めなさい。 $y = 3x^2 - 12x + 7$(解いて撮る・段 2)
正しい答え: $(2, -5)$
結果: 正解・50秒
スキル: 平方完成(quad.vertex_form) ○
"""


def materials(with_step_ahead):
    request = {
        "count": 5, "accuracy_last_10": 1.0, "level_cap": None,
        "skills": [{"id": sid, "status": status, "attempts": attempts, "cleared": cleared} for sid, _, status, attempts, cleared in SKILLS],
        "allowed_skill_ids": [sid for sid, _, _, _, _ in SKILLS],
        "skill_level_caps": {}, "flow": {}, "goal_ready": [], "goal_cleared": [], "needs_evidence": [], "surprise_due": [], "stuck_today": [],
        "split_requests": [],
        "subunits": [{"id": "sub-vertex", "title": "頂点の座標が求められる", "unit": "二次関数"}, {"id": "sub-minmax", "title": "最大値・最小値が求められる", "unit": "二次関数"}],
    }
    if with_step_ahead:
        request["step_ahead"] = [{"skill_id": NEAR, "next_skill_ids": NEXT}]
    return request


def ask(model, key, with_step_ahead):
    schema = json.loads((PROMPTS / "timeline_batch.json").read_text())
    system = [
        {"type": "text", "text": (PROMPTS / "timeline_shared.md").read_text()},
        {"type": "text", "text": LOG},
        {"type": "text", "text": "Answer with exactly one JSON object and nothing else. It must validate against this JSON Schema:\n" + json.dumps(schema, ensure_ascii=False, sort_keys=True)},
    ]
    task = (PROMPTS / "timeline_instructions.md").read_text().strip()
    text = task + "\n\n# 今回の材料\n\n" + json.dumps(materials(with_step_ahead), ensure_ascii=False, indent=2)
    body = {"model": model, "max_tokens": 24000, "system": system, "messages": [{"role": "user", "content": text}]}
    req = urllib.request.Request("https://api.anthropic.com/v1/messages", data=json.dumps(body).encode(),
                                 headers={"x-api-key": key, "anthropic-version": "2023-06-01", "content-type": "application/json"})
    started = time.time()
    with urllib.request.urlopen(req, timeout=300) as r:
        reply = json.loads(r.read())
    usage = reply.get("usage", {})
    rin, rout = RATES.get(model, (0, 0))
    usd = usage.get("input_tokens", 0) * rin / 1e6 + usage.get("output_tokens", 0) * rout / 1e6
    raw = "".join(block.get("text", "") for block in reply.get("content", []) if block.get("type") == "text").strip()
    if raw.startswith("```"):
        raw = raw.split("\n", 1)[1].rsplit("```", 1)[0]
    try:
        cards = json.loads(raw[raw.index("{"):raw.rindex("}") + 1]).get("cards", [])
    except Exception as error:  # 形が読めなかった時も、結果として残す。
        return {"step_ahead": with_step_ahead, "error": str(error)[:120], "stop": reply.get("stop_reason"), "usd": round(usd, 4)}
    rows = []
    hit = None
    for index, card in enumerate(cards):
        skills = card.get("skills", [])
        new = [s for s in skills if s in NEXT]
        is_hit = NEAR in skills and bool(new) and card.get("kind") == "solve"
        if is_hit and hit is None:
            hit = index + 1
        rows.append({"n": index + 1, "kind": card.get("kind"), "level": card.get("level"), "skills": skills, "howto": bool(card.get("howto")),
                     "text": " ".join(str(card.get(k) or "") for k in ("prompt", "math", "question"))[:110]})
    return {"step_ahead": with_step_ahead, "hit_position": hit, "cards": rows, "seconds": round(time.time() - started, 1),
            "input_tokens": usage.get("input_tokens"), "output_tokens": usage.get("output_tokens"), "usd": round(usd, 4)}


def main(model, with_runs, without_runs):
    key = pathlib.Path(os.environ["DEVBOX_ANTHROPIC_KEY_FILE"]).read_text().strip()
    results = [ask(model, key, True) for _ in range(with_runs)] + [ask(model, key, False) for _ in range(without_runs)]
    for result in results:
        print(json.dumps(result, ensure_ascii=False))
    def count(flag):
        chosen = [r for r in results if r["step_ahead"] == flag]
        return f"{sum(1 for r in chosen if r.get('hit_position'))}/{len(chosen)}"
    print(json.dumps({"model": model, "hit_with_step_ahead": count(True), "hit_without": count(False),
                      "usd_total": round(sum(r.get("usd", 0) for r in results), 4)}, ensure_ascii=False))


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]), int(sys.argv[3]))
