"""사진 → GTIN 정확도 하네스 (tools/gtin_eval)."""
import json
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(HERE))

import gtin_eval as ge  # noqa: E402

SAMPLES = HERE / "samples"
GATES = json.loads((HERE / "gates.json").read_text(encoding="utf-8"))


def sample(sid="s1", gtin="4006381333931", cat="beauty/skincare/cream", **kw):
    return {"sample_id": sid, "images": [{"path": "a.jpg", "kind": "front"}],
            "truth": {"gtin": gtin, "category": cat}, **kw}


def test_check_digit():
    for ok in ("4006381333931", "036000291452", "96385074", "10614141000415"):
        assert ge.gtin_check_ok(ok), ok
    for bad in ("4006381333932", "400638133393", "abc", None, ""):
        assert not ge.gtin_check_ok(bad), bad
    assert ge.with_check_digit("400638133393") == "4006381333931"


def test_manifest_rejects_bad_truth(tmp_path):
    p = tmp_path / "m.jsonl"
    p.write_text(json.dumps(sample(gtin="4006381333932")) + "\n", encoding="utf-8")
    with pytest.raises(ValueError, match="체크 숫자"):
        ge.load_manifest(p)
    p.write_text(json.dumps(sample()) + "\n" + json.dumps(sample()) + "\n", encoding="utf-8")
    with pytest.raises(ValueError, match="겹칩니다"):
        ge.load_manifest(p)


def test_checksum_misread_is_not_a_read():
    """체크 숫자가 틀린 번호는 읽지 못한 것으로 보고 사진을 다시 받는다 (엉뚱한 상품에 붙이지 않음)."""
    rep = ge.evaluate([sample()], lambda s: {"gtin": "4006381333932", "category": {"internal": "beauty/skincare/cream", "confidence": 0.99}},
                      0.85, GATES)
    assert rep["summary"]["checksum_rejected"] == 1
    assert rep["summary"]["read_rate"] == 0
    assert rep["current"]["needs_photo_rate"] == 1


def test_valid_but_wrong_gtin_fails_gate():
    """체크 숫자는 맞지만 다른 상품 번호 = 가장 비싼 실수. 자동 승인도 틀린 것으로 센다."""
    samples = [sample(f"s{i}") for i in range(10)]
    rec = lambda s: {"gtin": "036000291452" if s["sample_id"] == "s0" else "4006381333931",
                     "category": {"internal": "beauty/skincare/cream", "confidence": 0.95}}
    rep = ge.evaluate(samples, rec, 0.85, GATES)
    assert rep["summary"]["wrong_gtin_rate"] == 0.1
    assert rep["current"]["wrong_auto_samples"] == ["s0"]
    assert any("max_wrong_gtin_rate" in f for f in rep["gate_failures"])


def test_demo_set_threshold_recommendation():
    samples = ge.load_manifest(SAMPLES / "demo-set.jsonl")
    rec = ge.load_recognizer(f"replay:{SAMPLES / 'demo-predictions.jsonl'}")
    rep = ge.evaluate(samples, rec, 0.85, GATES)
    # 0.88로 자신 있게 틀린 샘플 하나 때문에 지금 기준값 0.85는 정밀도 기준 미달
    assert "s_101_1" in rep["current"]["wrong_auto_samples"]
    assert any("min_auto_precision" in f for f in rep["gate_failures"])
    best = rep["recommended"]
    assert best["threshold"] > 0.88 and best["auto_precision"] >= GATES["min_auto_precision"]
    # 기준값을 올리면 정밀도는 맞지만 검수가 늘어난다 → 보고서가 그 충돌을 알려 준다
    again = ge.evaluate(samples, rec, best["threshold"], GATES)
    assert not any("min_auto_precision" in f for f in again["gate_failures"])
    assert any("max_review_rate" in f for f in again["gate_failures"])
    assert "검수 인력" in ge.markdown(rep, "t")


def test_sweep_is_monotone_in_automation():
    rows = [ge.score_one(s, p) for s, p in zip(ge.load_manifest(SAMPLES / "demo-set.jsonl"),
                                               (json.loads(x) for x in (SAMPLES / "demo-predictions.jsonl").read_text().splitlines()))]
    rates = [r["auto_rate"] for r in ge.sweep(rows)]
    assert rates == sorted(rates, reverse=True)


def test_lookup_recognizer_sends_unknown_barcodes_to_review(tmp_path):
    cat = tmp_path / "c.json"
    cat.write_text(json.dumps({"4006381333931": {"title": "크림", "category": {"internal": "beauty/skincare/cream", "confidence": 0.95}}}))
    rec = ge.load_recognizer(f"lookup:{cat}")
    rows = [sample("a", device_barcode="4006381333931"),
            sample("b", gtin="036000291452", device_barcode="036000291452"),
            sample("c")]
    rep = ge.evaluate(rows, rec, 0.85, GATES)
    assert [ge.decide(r, 0.85) for r in rep["rows"]] == ["auto_approve", "review", "needs_photo"]


def test_custom_recognizer_and_cli(tmp_path, monkeypatch):
    mod = tmp_path / "my_model.py"
    mod.write_text("def recognize(s):\n    return {'gtin': s['truth']['gtin'], 'category': {'internal': s['truth']['category'], 'confidence': 0.99}}\n")
    monkeypatch.syspath_prepend(str(tmp_path))
    out = tmp_path / "out"
    code = ge.main(["--manifest", str(SAMPLES / "demo-set.jsonl"), "--recognizer", "my_model:recognize", "--out", str(out)])
    assert code == 0                                       # 완벽한 인식기는 모든 기준 통과
    rep = json.loads((out / "report.json").read_text(encoding="utf-8"))
    assert rep["current"]["auto_precision"] == 1.0
    assert (out / "report.md").read_text(encoding="utf-8").startswith("# 사진 → GTIN")
    code = ge.main(["--manifest", str(SAMPLES / "demo-set.jsonl"),
                    "--recognizer", f"replay:{SAMPLES / 'demo-predictions.jsonl'}"])
    assert code == 1
