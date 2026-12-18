"""데모 시간 넘기기가 남긴 운영 시계 어긋남 바로잡기 (aip_demo/clock_fix.py)."""
from datetime import timedelta

from aip_demo import clock_fix, referral

ME = "usr_DEMOUSER01"
WEEK = timedelta(days=7)


def approve(gw, i):
    referral.on_approved(gw, {"user_id": ME, "registration_id": f"reg_T{i:06d}"}, f"prd_T{i:012d}")


def test_undo_demo_clock_shifts_only_records_made_after_advance(gw):
    start = gw.clock.now()
    for i in range(10):  # 시간 넘기기 전: 첫 10개 보너스
        approve(gw, i)
    before = [dict(e) for e in gw.rewards]
    gw.advance_time_demo(int(WEEK.total_seconds()))  # 데모 '지급 대기 기간 지나기'
    gw.rewards[0]["status"] = "granted"  # sweep 흉내와 무관하게, 옛 기록 내용은 그대로 남아야 함
    approve(gw, 10)  # 시간 넘기기 뒤: 11번째 추가 등록 50원 (만든 시각이 7일 앞서 찍힘)
    new = gw.rewards[-1]
    assert new["created_at"] == start + WEEK

    out = clock_fix.undo_demo_clock(gw, real_now=start + timedelta(hours=1))

    assert out == {"offset_removed_s": 7 * 86400, "records": 1, "dates": 2}
    assert gw.clock.offset == timedelta(0)
    assert new["created_at"] == start and new["available_at"] == start + WEEK
    old = gw.rewards[0]
    assert old["created_at"] == before[0]["created_at"] and old["available_at"] == before[0]["available_at"]
    assert clock_fix.undo_demo_clock(gw, real_now=start) is None  # 두 번째 시작에서는 할 일 없음


def test_no_offset_no_change(gw):
    approve(gw, 0)
    assert clock_fix.undo_demo_clock(gw) is None
