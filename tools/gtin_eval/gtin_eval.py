"""사진 → GTIN·카테고리 인식 정확도 하네스.

사용자가 찍은 상품 사진(앞면·바코드)으로 GTIN과 카테고리를 맞히는 인식기를, 정답이 달린 사진 묶음으로 채점한다.
무엇을 재는가 (spec/v0.2/registration.md의 결정과 같은 기준):
- 바코드 읽힘률, 체크섬 오류로 걸러진 오독, 잘못 읽은 GTIN 비율 (잘못된 상품에 수요·리워드가 붙는 가장 비싼 실수)
- 카테고리 정확도 (전체 경로, 최상위)
- 정책의 자동 승인 기준(category_auto_approve_confidence)에서: 자동 승인률, 자동 승인 정밀도, 틀린 자동 승인, 검수 대기 비율과 검수 시간
- 기준값을 0.50~0.99로 바꿔 가며 같은 지표 → 목표 정밀도를 지키는 가장 낮은 기준값 추천
- 촬영 조건(조명, 각도, 바코드 상태, 카테고리)별 분해
- 출시 기준(gates.json)을 못 넘으면 종료 코드 1 (CI에서 막을 수 있음)

인식기는 바꿔 끼운다.
- replay:<predictions.jsonl>  다른 시스템(모델, 외부 API)을 미리 돌려 둔 결과를 채점
- lookup:<catalog.json>       앱이 기기에서 읽은 바코드(device_barcode) + 바코드 DB 조회 (데모 서버와 같은 경로)
- <모듈>:<함수>               함수(sample) -> {"gtin", "category": {"internal", "confidence"}, "title", "brand"}

    python tools/gtin_eval/gtin_eval.py --manifest tools/gtin_eval/samples/demo-set.jsonl \\
        --recognizer replay:tools/gtin_eval/samples/demo-predictions.jsonl --out /tmp/gtin-report
"""
from __future__ import annotations

import argparse
import importlib
import json
import sys
from collections import defaultdict
from pathlib import Path
from typing import Callable, Iterable

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
DEFAULT_POLICY = ROOT / "demo" / "mcp-server" / "aip_demo" / "fee-policy.demo.json"
DEFAULT_GATES = HERE / "gates.json"
TAG_KEYS = ("lighting", "angle", "barcode")

Recognizer = Callable[[dict], dict]


# ------------------------------------------------------------------ GTIN

def gtin_check_ok(code: str | None) -> bool:
    """GTIN-8/12/13/14 체크 숫자 (GS1 mod 10)."""
    if not code or not code.isdigit() or len(code) not in (8, 12, 13, 14):
        return False
    digits = [int(c) for c in code]
    body, check = digits[:-1], digits[-1]
    total = sum(d * (3 if i % 2 == 0 else 1) for i, d in enumerate(reversed(body)))
    return (10 - total % 10) % 10 == check


def with_check_digit(body: str) -> str:
    for d in "0123456789":
        if gtin_check_ok(body + d):
            return body + d
    raise ValueError(body)


# ------------------------------------------------------------------ 데이터

def load_manifest(path: Path) -> list[dict]:
    """한 줄에 한 사진 묶음. 필수: sample_id, images[{path, kind}], truth{gtin, category}. 선택: tags, device_barcode."""
    samples, seen = [], set()
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        s = json.loads(line)
        where = f"{path.name}:{n}"
        sid = s.get("sample_id")
        if not sid or sid in seen:
            raise ValueError(f"{where}: sample_id가 없거나 겹칩니다")
        seen.add(sid)
        if not s.get("images") or any(i.get("kind") not in ("front", "barcode", "back", "side") for i in s["images"]):
            raise ValueError(f"{where}: images[{{path, kind: front|barcode|back|side}}]가 필요합니다")
        t = s.get("truth") or {}
        if not gtin_check_ok(t.get("gtin")):
            raise ValueError(f"{where}: 정답 GTIN({t.get('gtin')})의 체크 숫자가 틀립니다. 포장의 바코드 번호를 다시 확인하세요")
        if not t.get("category"):
            raise ValueError(f"{where}: 정답 카테고리(truth.category)가 필요합니다")
        samples.append(s)
    if not samples:
        raise ValueError(f"{path}: 샘플이 없습니다")
    return samples


def replay(path: Path) -> Recognizer:
    preds = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.strip():
            p = json.loads(line)
            preds[p["sample_id"]] = p
    return lambda s: preds.get(s["sample_id"], {})


def lookup(path: Path) -> Recognizer:
    """기기에서 읽은 바코드로 바코드 DB를 찾는다. 사진에서 카테고리를 뽑는 단계는 없다 (데모 서버와 같음)."""
    catalog = json.loads(path.read_text(encoding="utf-8"))

    def rec(s: dict) -> dict:
        code = s.get("device_barcode")
        if not code:
            return {}
        info = catalog.get(code)
        if not info:
            return {"gtin": code}
        return {"gtin": code, "category": info["category"], "title": info.get("title"), "brand": info.get("brand")}
    return rec


def load_recognizer(spec: str) -> Recognizer:
    kind, _, arg = spec.partition(":")
    if kind == "replay":
        return replay(Path(arg))
    if kind == "lookup":
        return lookup(Path(arg))
    if not arg:
        raise ValueError("인식기는 replay:<파일>, lookup:<파일>, <모듈>:<함수> 중 하나입니다")
    return getattr(importlib.import_module(kind), arg)


# ------------------------------------------------------------------ 채점

def _norm(text: str | None) -> str:
    return "".join((text or "").split()).lower()


def score_one(s: dict, pred: dict) -> dict:
    """샘플 하나의 결과. 기준값과 무관한 부분만 계산한다."""
    truth = s["truth"]
    raw = pred.get("gtin")
    read = bool(raw) and gtin_check_ok(raw)
    cat = pred.get("category") or {}
    r = {
        "sample_id": s["sample_id"],
        "tags": {**{k: s.get("tags", {}).get(k, "-") for k in TAG_KEYS},
                 "category_l1": truth["category"].split("/")[0]},
        "read": read,
        "checksum_rejected": bool(raw) and not read,
        "gtin_ok": read and raw == truth["gtin"],
        "pred_gtin": raw,
        "pred_category": cat.get("internal"),
        "confidence": float(cat.get("confidence", 0.0)) if cat.get("internal") else 0.0,
        "category_ok": cat.get("internal") == truth["category"],
        "category_l1_ok": (cat.get("internal") or "").split("/")[0] == truth["category"].split("/")[0],
    }
    r["both_ok"] = r["gtin_ok"] and r["category_ok"]
    if truth.get("title") and pred.get("title"):
        r["title_ok"] = _norm(pred["title"]) == _norm(truth["title"])
    if truth.get("brand") and pred.get("brand"):
        r["brand_ok"] = _norm(pred["brand"]) == _norm(truth["brand"])
    return r


def decide(r: dict, threshold: float) -> str:
    """registration.md의 결정: 못 읽으면 사진 다시, 기준 이상이면 자동 승인, 아니면 검수."""
    if not r["read"]:
        return "needs_photo"
    if r["pred_category"] and r["confidence"] >= threshold:
        return "auto_approve"
    return "review"


def _rate(a: int, b: int) -> float | None:
    return round(a / b, 4) if b else None


def at_threshold(rows: list[dict], threshold: float) -> dict:
    n = len(rows)
    d = [decide(r, threshold) for r in rows]
    auto = [r for r, x in zip(rows, d) if x == "auto_approve"]
    wrong = [r for r in auto if not r["both_ok"]]
    review = d.count("review")
    return {
        "threshold": round(threshold, 2),
        "auto_rate": _rate(len(auto), n),
        "auto_precision": _rate(len(auto) - len(wrong), len(auto)),
        "wrong_auto": len(wrong),
        "wrong_auto_samples": [r["sample_id"] for r in wrong],
        "review_rate": _rate(review, n),
        "needs_photo_rate": _rate(d.count("needs_photo"), n),
    }


def summarize(rows: list[dict]) -> dict:
    n = len(rows)
    reads = [r for r in rows if r["read"]]
    with_cat = [r for r in reads if r["pred_category"]]
    out = {
        "n": n,
        "read_rate": _rate(len(reads), n),
        "checksum_rejected": sum(r["checksum_rejected"] for r in rows),
        "gtin_accuracy_on_read": _rate(sum(r["gtin_ok"] for r in reads), len(reads)),
        "wrong_gtin_rate": _rate(sum(not r["gtin_ok"] for r in reads), n),
        "category_accuracy": _rate(sum(r["category_ok"] for r in with_cat), len(with_cat)),
        "category_l1_accuracy": _rate(sum(r["category_l1_ok"] for r in with_cat), len(with_cat)),
    }
    for k in ("title_ok", "brand_ok"):
        have = [r for r in rows if k in r]
        if have:
            out[k.replace("_ok", "_match")] = _rate(sum(r[k] for r in have), len(have))
    return out


def sweep(rows: list[dict], lo: int = 50, hi: int = 99) -> list[dict]:
    return [at_threshold(rows, t / 100) for t in range(lo, hi + 1)]


def recommend(table: list[dict], min_precision: float) -> dict | None:
    """목표 정밀도를 지키면서 자동 승인을 가장 많이 하는 (= 가장 낮은) 기준값."""
    ok = [r for r in table if r["auto_precision"] is not None and r["auto_precision"] >= min_precision]
    return min(ok, key=lambda r: r["threshold"]) if ok else None


def breakdown(rows: list[dict], threshold: float) -> dict:
    out: dict[str, dict] = {}
    for key in (*TAG_KEYS, "category_l1"):
        groups: dict[str, list] = defaultdict(list)
        for r in rows:
            groups[r["tags"][key]].append(r)
        if len(groups) <= 1 and "-" in groups:
            continue
        out[key] = {v: {**summarize(g), **{k: at_threshold(g, threshold)[k] for k in ("auto_rate", "auto_precision", "wrong_auto")}}
                    for v, g in sorted(groups.items())}
    return out


def check_gates(summary: dict, current: dict, gates: dict) -> list[str]:
    """출시 기준. 못 넘은 항목의 설명 목록 (비면 통과)."""
    fails = []

    def low(name, value, limit, label):
        if limit is not None and (value is None or value < limit):
            fails.append(f"{label} {value} < 기준 {limit} ({name})")

    def high(name, value, limit, label):
        if limit is not None and value is not None and value > limit:
            fails.append(f"{label} {value} > 기준 {limit} ({name})")

    low("min_read_rate", summary["read_rate"], gates.get("min_read_rate"), "바코드 읽힘률")
    high("max_wrong_gtin_rate", summary["wrong_gtin_rate"], gates.get("max_wrong_gtin_rate"), "잘못 읽은 GTIN 비율")
    low("min_auto_precision", current["auto_precision"], gates.get("min_auto_precision"), "자동 승인 정밀도")
    high("max_review_rate", current["review_rate"], gates.get("max_review_rate"), "검수 대기 비율")
    return fails


def evaluate(samples: Iterable[dict], recognizer: Recognizer, threshold: float, gates: dict) -> dict:
    rows = [score_one(s, recognizer(s) or {}) for s in samples]
    summary = summarize(rows)
    current = at_threshold(rows, threshold)
    table = sweep(rows)
    rec = recommend(table, gates.get("min_auto_precision", 0.99))
    sec = gates.get("review_seconds_per_item", 40)
    return {
        "summary": summary,
        "current": current,
        "review_hours_per_10k": round((current["review_rate"] or 0) * 10_000 * sec / 3600, 1),
        "recommended": rec,
        "sweep": table,
        "breakdown": breakdown(rows, threshold),
        "gate_failures": check_gates(summary, current, gates),
        "gates": gates,
        "rows": rows,
    }


# ------------------------------------------------------------------ 보고서

def _pct(v: float | None) -> str:
    return "-" if v is None else f"{v * 100:.1f}%"


def markdown(rep: dict, title: str) -> str:
    s, c, rec = rep["summary"], rep["current"], rep["recommended"]
    lines = [f"# 사진 → GTIN 인식 정확도: {title}", ""]
    lines.append("**출시 기준 통과**" if not rep["gate_failures"] else "**출시 기준 미달**")
    lines += [f"- {f}" for f in rep["gate_failures"]]
    lines += ["", "## 전체", "", "| 지표 | 값 |", "| --- | --- |",
              f"| 샘플 | {s['n']} |",
              f"| 바코드 읽힘률 | {_pct(s['read_rate'])} |",
              f"| 체크 숫자로 걸러낸 오독 | {s['checksum_rejected']}건 |",
              f"| 읽은 것 중 GTIN 정확도 | {_pct(s['gtin_accuracy_on_read'])} |",
              f"| 잘못 읽은 GTIN (전체 대비) | {_pct(s['wrong_gtin_rate'])} |",
              f"| 카테고리 정확도 (전체 경로) | {_pct(s['category_accuracy'])} |",
              f"| 카테고리 정확도 (최상위) | {_pct(s['category_l1_accuracy'])} |"]
    if "title_match" in s:
        lines.append(f"| 상품명 일치 | {_pct(s['title_match'])} |")
    lines += ["", f"## 지금 기준값 {c['threshold']}에서", "",
              f"- 자동 승인 {_pct(c['auto_rate'])}, 정밀도 {_pct(c['auto_precision'])}, 틀린 자동 승인 {c['wrong_auto']}건"
              + (f" ({', '.join(c['wrong_auto_samples'])})" if c["wrong_auto_samples"] else ""),
              f"- 검수 대기 {_pct(c['review_rate'])} (등록 1만 건당 검수 약 {rep['review_hours_per_10k']}시간), "
              f"사진 다시 요청 {_pct(c['needs_photo_rate'])}"]
    target = rep["gates"].get("min_auto_precision", 0.99)
    lines += ["", "## 기준값 추천", ""]
    if rec:
        lines.append(f"정밀도 {_pct(target)} 이상을 지키는 가장 낮은 기준값은 **{rec['threshold']:.2f}** 입니다 "
                     f"(자동 승인 {_pct(rec['auto_rate'])}, 검수 {_pct(rec['review_rate'])}). "
                     "정책 `operational.category_auto_approve_confidence`를 바꾸려면 관제 콘솔에서 새 정책 버전을 제안하세요.")
        cap = rep["gates"].get("max_review_rate")
        if cap is not None and (rec["review_rate"] or 0) > cap:
            lines.append(f"다만 그 기준값에서는 검수 대기가 {_pct(rec['review_rate'])}로 기준 {_pct(cap)}를 넘습니다. "
                         "기준값만으로는 둘 다 맞출 수 없으니 인식 모델을 고치거나(틀린 샘플 참고) 검수 인력을 늘려야 합니다.")
    else:
        lines.append(f"어떤 기준값으로도 정밀도 {_pct(target)}를 넘지 못합니다. 자동 승인을 끄고(기준 1.0) 전부 검수하세요.")
    lines += ["", "| 기준값 | 자동 승인 | 정밀도 | 틀린 자동 승인 | 검수 |", "| --- | --- | --- | --- | --- |"]
    for r in rep["sweep"]:
        if round(r["threshold"] * 100) % 5 == 0 or r is rec:
            lines.append(f"| {r['threshold']:.2f} | {_pct(r['auto_rate'])} | {_pct(r['auto_precision'])} | {r['wrong_auto']} | {_pct(r['review_rate'])} |")
    names = {"lighting": "조명", "angle": "각도", "barcode": "바코드 상태", "category_l1": "카테고리"}
    for key, groups in rep["breakdown"].items():
        lines += ["", f"## {names.get(key, key)}별", "",
                  "| 값 | 샘플 | 읽힘률 | GTIN 오독 | 카테고리 정확도 | 자동 승인 정밀도 |", "| --- | --- | --- | --- | --- | --- |"]
        for v, g in groups.items():
            lines.append(f"| {v} | {g['n']} | {_pct(g['read_rate'])} | {_pct(g['wrong_gtin_rate'])} | "
                         f"{_pct(g['category_accuracy'])} | {_pct(g['auto_precision'])} |")
    bad = [r for r in rep["rows"] if (r["read"] and not r["gtin_ok"]) or (r["pred_category"] and not r["category_ok"])]
    if bad:
        lines += ["", "## 틀린 샘플", "", "| 샘플 | 읽은 GTIN | 예측 카테고리 | 신뢰도 |", "| --- | --- | --- | --- |"]
        lines += [f"| {r['sample_id']} | {r['pred_gtin'] or '-'}{'' if r['gtin_ok'] or not r['read'] else ' ✗'} | "
                  f"{r['pred_category'] or '-'}{'' if r['category_ok'] else ' ✗'} | {r['confidence']:.2f} |" for r in bad]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="사진 → GTIN·카테고리 인식 정확도 하네스")
    ap.add_argument("--manifest", required=True, type=Path, help="정답이 달린 사진 묶음 (JSONL)")
    ap.add_argument("--recognizer", required=True, help="replay:<파일> | lookup:<카탈로그> | <모듈>:<함수>")
    ap.add_argument("--threshold", type=float, help="자동 승인 기준값 (기본: 정책 파일의 category_auto_approve_confidence)")
    ap.add_argument("--policy", type=Path, default=DEFAULT_POLICY, help="수수료·운영 정책 JSON")
    ap.add_argument("--gates", type=Path, default=DEFAULT_GATES, help="출시 기준 JSON")
    ap.add_argument("--out", type=Path, help="report.json, report.md를 쓸 폴더")
    a = ap.parse_args(argv)

    threshold = a.threshold
    if threshold is None:
        threshold = json.loads(a.policy.read_text(encoding="utf-8"))["operational"].get("category_auto_approve_confidence", 0.85)
    gates = json.loads(a.gates.read_text(encoding="utf-8"))
    rep = evaluate(load_manifest(a.manifest), load_recognizer(a.recognizer), threshold, gates)
    md = markdown(rep, f"{a.manifest.name} × {a.recognizer.split(':')[0]}")
    if a.out:
        a.out.mkdir(parents=True, exist_ok=True)
        (a.out / "report.json").write_text(json.dumps(rep, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
        (a.out / "report.md").write_text(md, encoding="utf-8")
    sys.stdout.write(md)
    return 1 if rep["gate_failures"] else 0


if __name__ == "__main__":
    sys.exit(main())
