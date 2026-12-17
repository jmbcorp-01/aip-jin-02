"""AI 비서 고객사 이용료: 측정(그 달 실제로 쓴 가구) → 요금 설정 → 월 청구서 → 입금·취소 → CSV."""
from datetime import timedelta

import pytest

from aip_demo import billing, schemas
from aip_demo.admin import Admin
from aip_demo.gateway import GatewayError

ADMIN = {"operator_id": "op_t", "name": "테스트", "roles": ["policy_admin", "reviewer"]}
VIEWER = {"operator_id": "op_v", "name": "보기", "roles": []}


def grant(uid, host="chat.acme.ai", share=True):
    return {"user_id": uid, "client_id": f"https://{host}/client.json", "client_host": host,
            "share": {"reorder": share, "changed_at": 1}}


def adm(gw, op=ADMIN):
    return Admin(gw, op)


def new_customer(gw, **kw):
    data = {"name": "에이크미", "biz_no": "1234567890", "ceo_name": "김대표", "contact_email": "bill@acme.ai",
            "domains": ["acme.ai"]} | kw
    return adm(gw).call("admin.billing.customer.save",
                        {"customer": data, "reason": "계약", "idempotency_key": "cus-" + data["name"]})["customer"]


def test_counts_only_households_that_shared_and_used(gw):
    for _ in range(3):
        billing.record_call(gw, grant("u1"))
    billing.record_call(gw, grant("u2", share=False))      # 제공을 끈 가구: 호출만 셈
    billing.record_call(gw, grant("u3", host="api.chat.acme.ai"))  # 하위 도메인도 같은 회사
    billing.record_call(gw, grant("u9", host="other.example"))
    new_customer(gw)
    ov = adm(gw).call("admin.billing.overview", {})
    row = ov["rows"][0]["invoice"]
    assert row["status"] == "preview" and row["usage"]["billable_households"] == 2
    assert row["usage"]["connected_households"] == 3 and row["usage"]["calls"] == 5
    assert ov["unassigned"] == [{"host": "other.example", "calls": 1, "billable_households": 1,
                                 "connected_households": 1, "last_at": ov["unassigned"][0]["last_at"]}]
    # 가구는 가명으로만 남는다
    stored = gw.billing["usage"][ov["month"]]["chat.acme.ai"]["households"]
    assert all(k.startswith("hh_") and "u1" not in k for k in stored)


def test_free_period_by_default_then_price(gw):
    new_customer(gw, enterprise_monthly=1_000_000, enterprise_note="익명 집계")
    for u in range(10):
        billing.record_call(gw, grant(f"u{u}"))
    inv = adm(gw).call("admin.billing.overview", {})["rows"][0]["invoice"]
    assert inv["free"] and inv["total"] == 0 and inv["gross"] == 10 * 300 + 1_000_000
    a = adm(gw)
    with pytest.raises(GatewayError):
        a.call("admin.billing.settings.update", {"values": {"free_period": False}, "reason": " ",
                                                 "idempotency_key": "set-00001"})
    out = a.call("admin.billing.settings.update", {"values": {"free_period": False, "included_calls_per_household": 0,
                                                              "overage_per_1000_calls": 700},
                                                   "reason": "유료 전환", "idempotency_key": "set-00002"})
    assert out["changed"]["free_period"] == {"before": True, "after": False}
    inv = a.call("admin.billing.overview", {})["rows"][0]["invoice"]
    # 300×10 + 초과 10회 → 1,000회 단위 올림 1×700 + 1,000,000
    assert inv["supply"] == 3000 + 700 + 1_000_000 and inv["vat"] == inv["supply"] // 10
    assert inv["total"] == inv["supply"] + inv["vat"]
    assert gw.admin_audit[-1]["action"] == "billing.settings.update"
    with pytest.raises(GatewayError, match="policy_admin"):
        adm(gw, VIEWER).call("admin.billing.settings.update", {"values": {"vat_bps": 0}, "reason": "x",
                                                                "idempotency_key": "set-00003"})


def test_customer_free_until(gw):
    billing.update_settings(gw, {"free_period": False})
    month = billing.current_month(gw)
    c = new_customer(gw, free_until=billing._month_last_day(month).isoformat())
    billing.record_call(gw, grant("u1"))
    inv = adm(gw).call("admin.billing.overview", {})["rows"][0]["invoice"]
    assert inv["free"] and "~" in inv["free_reason"] and inv["total"] == 0
    assert c["biz_no"] == "123-45-67890"


def test_customer_validation(gw):
    new_customer(gw)
    a = adm(gw)
    bad = [{"name": ""}, {"name": "B", "biz_no": "123"}, {"name": "B", "domains": ["acme.ai"]},
           {"name": "B", "domains": ["not a domain"]}, {"name": "B", "contact_email": "x"},
           {"name": "B", "status": "deleted"}, {"name": "B", "password": "x"}]
    for i, data in enumerate(bad):
        with pytest.raises(GatewayError):
            a.call("admin.billing.customer.save", {"customer": data, "reason": "r", "idempotency_key": f"bad-{i:05d}"})


def test_issue_paid_void_and_export(gw):
    billing.update_settings(gw, {"free_period": False})
    c = new_customer(gw)
    month = billing.current_month(gw)
    for u in range(4):
        billing.record_call(gw, grant(f"u{u}"))
    a = adm(gw)
    with pytest.raises(GatewayError, match="끝난 달"):
        a.call("admin.billing.invoice.issue", {"customer_id": c["customer_id"], "month": month,
                                               "idempotency_key": "iss-00001"})
    gw.clock.advance(int(timedelta(days=40).total_seconds()))
    billing.record_call(gw, grant("u1"))  # 다음 달 사용은 지난달 청구서에 안 들어감
    inv = a.call("admin.billing.invoice.issue", {"customer_id": c["customer_id"], "month": month,
                                                 "idempotency_key": "iss-00002"})["invoice"]
    assert inv["number"] == f"NOD-{month.replace('-', '')}-001" and inv["status"] == "issued"
    assert inv["usage"]["billable_households"] == 4 and inv["supply"] == 1200 and inv["total"] == 1320
    # 확정 뒤 단가를 바꿔도 확정본은 그대로
    billing.update_settings(gw, {"price_per_household": 999})
    ov = a.call("admin.billing.overview", {"month": month})
    assert ov["closed"] and ov["rows"][0]["invoice"]["total"] == 1320
    with pytest.raises(GatewayError, match="이미 확정"):
        a.call("admin.billing.invoice.issue", {"customer_id": c["customer_id"], "month": month,
                                               "idempotency_key": "iss-00003"})
    csv = a.call("admin.billing.export", {"month": month})["csv"]
    assert "123-45-67890" in csv and ",1200,120,1320,미입금," in csv
    paid = a.call("admin.billing.invoice.paid", {"invoice_id": inv["invoice_id"], "paid_on": "2027-01-20",
                                                 "idempotency_key": "pay-00001"})["invoice"]
    assert paid["status"] == "paid" and paid["paid_on"] == "2027-01-20"
    assert ",입금,2027-01-20" in a.call("admin.billing.export", {"month": month})["csv"]
    v = a.call("admin.billing.invoice.void", {"invoice_id": inv["invoice_id"], "reason": "금액 정정",
                                              "idempotency_key": "void-0001"})["invoice"]
    assert v["status"] == "void"
    again = a.call("admin.billing.invoice.issue", {"customer_id": c["customer_id"], "month": month,
                                                   "idempotency_key": "iss-00004"})["invoice"]
    assert again["number"].endswith("-002") and again["total"] == 4 * 999 * 11 // 10
    actions = [x["action"] for x in gw.admin_audit]
    assert {"billing.invoice.issue", "billing.invoice.paid", "billing.invoice.void", "billing.export"} <= set(actions)


def test_issue_needs_tax_fields_and_active(gw):
    a = adm(gw)
    c = a.call("admin.billing.customer.save", {"customer": {"name": "작은회사", "domains": ["small.ai"]},
                                               "reason": "r", "idempotency_key": "cus-small1"})["customer"]
    gw.clock.advance(int(timedelta(days=40).total_seconds()))
    prev = billing.previous_month(gw)
    with pytest.raises(GatewayError, match="사업자번호"):
        a.call("admin.billing.invoice.issue", {"customer_id": c["customer_id"], "month": prev,
                                               "idempotency_key": "iss-small1"})
    a.call("admin.billing.customer.save", {"customer_id": c["customer_id"], "customer": {"status": "paused"},
                                           "reason": "r", "idempotency_key": "cus-small2"})
    with pytest.raises(GatewayError, match="멈춘"):
        a.call("admin.billing.invoice.issue", {"customer_id": c["customer_id"], "month": prev,
                                               "idempotency_key": "iss-small2"})


def test_month_helpers():
    assert billing._prev_month("2027-01") == "2026-12"
    assert billing._month_last_day("2026-02").isoformat() == "2026-02-28"
    assert billing._month_last_day("2026-12").isoformat() == "2026-12-31"


def test_responses_match_schema(gw):
    billing.update_settings(gw, {"free_period": False})
    c = new_customer(gw, enterprise_monthly=10000)
    billing.record_call(gw, grant("u1"))
    billing.record_call(gw, grant("u2", host="x.example"))
    a = adm(gw)
    month = billing.current_month(gw)
    out = {"admin.billing.overview": a.call("admin.billing.overview", {})}
    gw.clock.advance(int(timedelta(days=40).total_seconds()))
    out["admin.billing.invoice.issue"] = a.call("admin.billing.invoice.issue", {
        "customer_id": c["customer_id"], "month": month, "idempotency_key": "iss-schema1"})
    out["admin.billing.overview:closed"] = a.call("admin.billing.overview", {"month": month})
    out["admin.billing.export"] = a.call("admin.billing.export", {"month": month})
    out["admin.billing.settings.update"] = a.call("admin.billing.settings.update", {
        "values": {"vat_bps": 1000}, "reason": "r", "idempotency_key": "set-schema1"})
    for key, body in out.items():
        assert not schemas.errors_def("admin", key.split(":")[0], body), key
