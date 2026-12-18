"""미리보기·테스트용 샘플 응답을 데모 서버에서 뽑아 assets/sample_responses.json에 쓴다.

데모 서버의 관제 메서드가 바뀌면 다시 돌린다:
    python tool/make_samples.py        (저장소의 demo/mcp-server 를 씀)
"""
import copy
import json
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "demo" / "mcp-server"))

from aip_demo import seed  # noqa: E402
from aip_demo.admin import Admin  # noqa: E402
from aip_demo.gateway import Clock, Gateway  # noqa: E402

START = datetime(2026, 12, 9, 2, 0, tzinfo=timezone.utc)

gw = Gateway(clock=Clock(START), extra_products=300)  # 상품 조회 화면이 여러 페이지가 되도록 합성 상품을 더한다
alice = Admin(gw, seed.OPERATORS["demo-op-alice"])
bob = Admin(gw, seed.OPERATORS["demo-op-bob"])

# 감사 로그와 차단 이력이 보이도록 몇 가지를 처리해 둔다.
blk = alice.call("admin.block.create", {"target_type": "agent", "target_id": "agt_SPAMAGENT01",
                                        "reason": "홀드 대비 주문 비율 0.2% (홀드 남용)", "idempotency_key": "sample-0001"})
alice.call("admin.block.create", {"target_type": "offer", "target_id": "off_HUMIDGADGET1",
                                  "reason": "가품 신고 2건, 판매자 소명 대기", "idempotency_key": "sample-0002"})
alice.call("admin.block.lift", {"block_id": blk["item"]["block_id"], "reason": "에이전트 운영사 소명 확인",
                                "idempotency_key": "sample-0003"})
pol = copy.deepcopy(gw.current_policy())
pol.pop("approved_by", None)
pol["version"] = "2026.12.r2"
pol["effective_from"] = "2026-12-15T00:00:00+09:00"
pol["operational"]["reward"]["first_registration"]["amount"] = 600
pol["operational"]["reward"]["periods"] = [
    {"name": "출시 첫 2주", "from": "2026-12-15T00:00:00+09:00", "until": "2026-12-29T00:00:00+09:00",
     "amounts": {"starter_bonus": 7000, "first_registration": 700}},
]
bob.call("admin.policy.propose", {"policy": pol, "note": "출시 첫 2주 첫 10개 7,000원, 그 뒤 5,000원",
                                  "idempotency_key": "sample-0004"})

alice.call("admin.catalog.bulk", {"action": "set_category", "category": "household/kitchen/cleaner",
                                  "product_ids": ["prd_SYN000000003", "prd_SYN000000007"],
                                  "reason": "주방 세제가 세탁 세제로 잘못 분류됨", "idempotency_key": "sample-0005"})

# 계정 화면: OTP 운영자 한 명과 판매자 키 하나 (비밀값은 샘플에 넣지 않는다)
alice.call("admin.operator.create", {"name": "검수 담당 C", "roles": ["reviewer"], "idempotency_key": "sample-0006"})
alice.call("admin.seller.key.issue", {"seller_id": "slr_NEWSHOP0001", "label": "사무실 PC", "idempotency_key": "sample-0007"})

# 제조사 후보 화면: 합성 상품을 여러 가구가 등록한 것처럼 꾸미고, 회사 찾기 결과 몇 개를 넣어 둔다 (외부 호출 없음).
from aip_demo import maker_admin  # noqa: E402

syn = sorted(p for p in gw.products if p.startswith("prd_SYN"))[:10]
households = [92, 41, 27, 12, 33, 20, 9, 18, 7, 4]
n = 0
for pid, k in zip(syn, households):
    for h in range(k):
        n += 1
        gw.registrations[f"reg_SAMPLE{n:08d}"] = {
            "registration_id": f"reg_SAMPLE{n:08d}", "user_id": f"usr_SAMPLE{h:06d}", "status": "approved",
            "product_id": pid, "is_first_registrant": h == 0, "images": [], "reward": {"status": "none"},
            "repurchase_intent": h % 3 != 0, "created_at": START, "updated_at": START}
g = [gw.products[p]["gtins"][0] for p in syn]
found = [("(주)예시식품", "brand_owner", "foodsafety:C005", 0.95, ["식품안전나라 C005"]),
         ("(주)예시식품", "brand_owner", "gemini_search", 0.8, ["yesifood.co.kr", "openfoodfacts.org"]),
         ("(주)예시식품", "brand_owner", "gemini_search", 0.8, ["yesifood.co.kr"]),
         ("(주)예시식품", "brand_owner", "gemini_search", 0.7, ["coupang.com"]),
         ("예시생활(주)", "distributor", "gemini_search", 0.8, ["yesilife.com", "ssg.com"]),
         ("예시생활(주)", "distributor", "gemini_search", 0.75, ["yesilife.com"]),
         ("해태제과식품(주)", "brand_owner", "foodsafety:C005", 0.95, ["식품안전나라 C005"])]
maker_admin.maker_put(gw, [
    {"gtin": gt, "prefix": "8800050", "status": "estimated", "company": c, "role": r,
     "manufacturer": "예시공장(주)" if r == "distributor" else None, "product": gw.products[pid]["title"],
     "source": src, "confidence": cf, "evidence": ev}
    for gt, pid, (c, r, src, cf, ev) in zip(g, syn, found)])
alice.call("admin.maker.confirm", {"group_key": "company:해태제과식품", "company": "해태제과식품(주)", "role": "brand_owner",
                                   "contact": "080-000-0000 (고객센터, 라벨)", "reason": "제품 뒷면 라벨 판매원 표기와 일치",
                                   "idempotency_key": "sample-0008"})

# 가입 확인 대기: 확정한 회사에 제안 링크를 만들고, 그 회사가 스스로 가입해 운영자 확인을 기다리는 상태 (메일·국세청 호출 없음).
from aip_demo import accounts, seller_signup  # noqa: E402

from aip_demo import mailer, maker_offer  # noqa: E402

accounts.NOW = seller_signup.NOW = maker_offer.NOW = lambda: START.timestamp()
mails = []
mailer.send = lambda to, subject, body: mails.append(body)  # 샘플은 실제로 보내지 않는다
alice.call("admin.maker.offer.send", {"group_key": "company:해태제과식품", "channel": "email",
                                      "to": "partner@haitai.example", "idempotency_key": "sample-0009"})
inv = mails[-1].split("invite=")[1].split()[0]
seller_signup.invite_summary(gw, inv)  # 링크를 열었다
sent = []
seller_signup.start(gw, "partner@haitai.example", inv, send=lambda *a: sent.append(a[2]))
tk = seller_signup.verify(gw, sent[0].split("mail=")[1].split()[0])["ticket"]
b = seller_signup.business(gw, tk, {"brn": "1234567800", "company": "해태제과식품(주)", "ceo": "홍길동",
                                    "cs_phone": "080-000-0000", "mail_order_no": "2026-서울용산-0000",
                                    "agree_terms": True, "agree_privacy": True},
                           nts={"b_no": "1234567800", "b_stt": "계속사업자", "b_stt_cd": "01"})
seller_signup.otp(gw, b["ticket"], accounts.totp(b["totp_secret"]))

# 보낸 제안 하나 더: 예시생활은 확정하고 메일만 보낸 상태(아직 안 열림)
alice.call("admin.maker.confirm", {"group_key": "company:예시생활", "company": "예시생활(주)", "role": "distributor",
                                   "contact": "입점 문의 partner@yesilife.example · 1588-0000", "reason": "홈페이지 회사 소개와 일치",
                                   "idempotency_key": "sample-0010"})
alice.call("admin.maker.offer.send", {"group_key": "company:예시생활", "channel": "email",
                                      "to": "partner@yesilife.example", "idempotency_key": "sample-0011"})

# 통계 화면: 샘플 등록자에게 동네를 고르게 하고, 앱 사용 기록을 합성한다 (가명 키만, 실제 사람 없음).
import random  # noqa: E402

from aip_demo import analytics  # noqa: E402

rnd = random.Random(7)
places = [("서울특별시", "강남구"), ("서울특별시", "마포구"), ("경기도", "고양시 일산동구"), ("경기도", "성남시 분당구"),
          ("부산광역시", "해운대구"), ("인천광역시", None)]
for h in range(92):
    if h % 5:  # 다섯 명 중 넷만 동네를 골랐다
        sido, gu = places[h % len(places)]
        analytics.region_set(gw, f"usr_SAMPLE{h:06d}", sido, gu)
store = analytics.store_for(gw)
for day in range(7):
    for s in range(30 - day * 2):
        uid = f"usr_SAMPLE{rnd.randrange(92):06d}"
        ctx = {"os": rnd.choice(["ios", "android", "android", "web"]), "app_version": rnd.choice(["1.0.0", "1.0.0", "1.0.1"]),
               "session": f"s_sample{day:02d}{s:04d}"}
        ev = [{"name": "app_open", "props": {"cold": True}},
              {"name": "screen_view", "props": {"screen": "home"}}]
        if rnd.random() < 0.7:
            ev += [{"name": "scan_start", "props": {"entry": "home"}},
                   {"name": "screen_view", "props": {"screen": "scan", "prev_screen": "home", "prev_seconds": rnd.randrange(3, 40)}}]
            if rnd.random() < 0.8:
                ev.append({"name": "photo_taken", "props": {"kind": "front", "source": "camera"}})
                ok = rnd.random() < 0.75
                ev.append({"name": "barcode_read", "props": {"ok": ok, "method": "photo"}})
                if rnd.random() < 0.85:
                    st = rnd.choice(["approved"] * 6 + ["pending_review", "needs_photo"])
                    ev += [{"name": "registration_submit", "props": {"photos": 1, "has_barcode": ok, "intent": "yes"}},
                           {"name": "registration_result", "props": {"status": st, "ms": rnd.randrange(400, 4000)}}]
                else:
                    ev.append({"name": "scan_abandon", "props": {"step": "photos", "seconds": rnd.randrange(5, 90)}})
            else:
                ev.append({"name": "scan_abandon", "props": {"step": "camera", "seconds": rnd.randrange(2, 30)}})
        if rnd.random() < 0.3:
            ev.append({"name": "screen_view", "props": {"screen": "rewards", "prev_screen": "home", "prev_seconds": rnd.randrange(5, 60)}})
        if rnd.random() < 0.1:
            ev.append({"name": "api_call", "props": {"method": "registration.create", "ms": rnd.randrange(2000, 9000),
                                                     "ok": False, "reason": "NETWORK"}})
        for _ in range(3):
            ev.append({"name": "api_call", "props": {"method": "reward.ledger", "ms": rnd.randrange(60, 900), "ok": True}})
        gw.clock.offset = timedelta(days=-day, hours=rnd.randrange(0, 12))
        analytics.accept(gw, store, {"context": ctx, "events": ev}, uid)
gw.clock.offset = timedelta(0)

# AI 비서 이용료: 고객사 둘, 지난달(11월) 사용과 확정 청구서 하나, 이번 달 사용, 묶지 않은 비서 하나.
from aip_demo import billing  # noqa: E402


def _bill_calls(host, n_households, calls_each, shared_every=1, prefix="b"):
    for i in range(n_households):
        g = {"user_id": f"{prefix}{host}{i}", "client_id": f"https://{host}/c.json", "client_host": host,
             "share": {"reorder": i % shared_every == 0, "changed_at": 1}}
        for _ in range(calls_each):
            billing.record_call(gw, g)


alice.call("admin.billing.customer.save", {"customer": {
    "name": "에이아이챗 주식회사", "biz_no": "2208812345", "ceo_name": "박지윤", "contact_email": "billing@aichat.example",
    "address": "서울시 강남구 테헤란로 1", "domains": ["aichat.example"], "enterprise_monthly": 500000,
    "enterprise_note": "익명 집계 리포트"}, "reason": "계약 체결", "idempotency_key": "sample-bill-1"})
alice.call("admin.billing.customer.save", {"customer": {
    "name": "홈비서랩", "biz_no": "1058877777", "ceo_name": "이도현", "contact_email": "pay@homebot.example",
    "domains": ["homebot.example"], "free_until": "2027-03-31"}, "reason": "파일럿 3개월 무료",
    "idempotency_key": "sample-bill-2"})
gw.clock.offset = timedelta(days=-20)
_bill_calls("app.aichat.example", 1240, 3, shared_every=4, prefix="n")
_bill_calls("homebot.example", 180, 2, prefix="n")
gw.clock.offset = timedelta(0)
billing.update_settings(gw, {"free_period": False})
nov = alice.call("admin.billing.invoice.issue", {"customer_id": next(
    c for c in gw.billing["customers"].values() if c["name"].startswith("에이아이챗"))["customer_id"],
    "month": "2026-11", "idempotency_key": "sample-bill-3"})
_bill_calls("app.aichat.example", 860, 2, shared_every=3)
_bill_calls("homebot.example", 95, 4)
_bill_calls("assistant.newcomer.example", 42, 5, shared_every=2)
billing.update_settings(gw, {"free_period": True})

# 회원 관리 화면: 샘플 등록자 몇 명을 가입한 회원처럼 꾸민다 (가명 키, 전화 뒤 4자리만, 실제 사람 없음).
from aip_demo import member_admin  # noqa: E402

provs = [["kakao"], ["naver"], ["apple"], ["google", "kakao"], ["kakao"], ["kakao"], ["naver"], ["apple"]]
for h in range(40):
    uid = f"usr_SAMPLE{h:06d}"
    gw.users.setdefault(uid, {"user_id": uid, "status": "active", "display": "사용자"})
    gw.users[uid].update(providers=provs[h % len(provs)], joined_at=START - timedelta(days=h % 9, hours=h),
                         phone_hash=None if h % 11 == 7 else f"ph{h}", phone_last4=None if h % 11 == 7 else f"{(h * 1373) % 10000:04d}",
                         device_id=f"dev_S{h if h not in (5, 6) else 5}")
alice.call("admin.member.hold", {"user_ids": ["usr_SAMPLE000005"], "hold": True, "reason": "같은 기기 두 계정, 확인 중",
                                 "idempotency_key": "sample-mem-1"})
alice.call("admin.member.note", {"user_id": "usr_SAMPLE000005", "text": "12/18 고객센터 문의: 가족이 같은 폰을 같이 씀",
                                 "idempotency_key": "sample-mem-2"})
alice.call("admin.company.note", {"key": "company:해태제과식품", "text": "전화로 입점 담당자 확인, 가입 확인 뒤 가격 입력 예정",
                                  "idempotency_key": "sample-com-1"})
alice.call("admin.company.owner", {"key": "company:해태제과식품", "operator_id": "opr_ALICE00001", "idempotency_key": "sample-com-2"})

out = {}
for m in ["admin.me", "admin.dashboard", "admin.review.list", "admin.claim.list", "admin.abuse.list",
          "admin.dispute.list", "admin.policy.list", "admin.block.list", "admin.audit.list", "admin.settings.get", "admin.content.get",
          "admin.proxy.queue", "admin.proxy.stores", "admin.job.list", "admin.operator.list", "admin.seller.list",
          "admin.seller.key.list", "admin.maker.candidates", "admin.maker.offer.list",
          "admin.stats.usage", "admin.stats.data"]:
    out[m] = alice.call(m, {})
for gk in ("company:해태제과식품", "company:예시생활"):
    out["admin.maker.offer.preview:" + gk] = alice.call("admin.maker.offer.preview", {"group_key": gk})
out["admin.member.search"] = alice.call("admin.member.search", {})
for uid in ("usr_SAMPLE000005", "usr_SAMPLE000000"):
    out["admin.member.get:" + uid] = alice.call("admin.member.get", {"user_id": uid})
out["admin.member.get"] = out["admin.member.get:usr_SAMPLE000005"]
out["admin.company.list"] = alice.call("admin.company.list", {})
for st in ("pending", "sent", "selling", "confirmed"):
    out["admin.company.list:" + st] = alice.call("admin.company.list", {"stage": st})
for row in out["admin.company.list"]["items"]:
    out["admin.company.get:" + row["key"]] = alice.call("admin.company.get", {"key": row["key"]})
out["admin.billing.overview"] = alice.call("admin.billing.overview", {})
out["admin.billing.overview:2026-11"] = alice.call("admin.billing.overview", {"month": "2026-11"})
out["admin.stats.regional"] = alice.call("admin.stats.regional", {"days": 365})
out["admin.seller.list:pending_review"] = alice.call("admin.seller.list", {"status": "pending_review"})
out["admin.proxy.queue:proxy_purchased"] = alice.call("admin.proxy.queue", {"status": "proxy_purchased"})
# 상품 조회는 앱이 샘플 행 전체를 받아 서버와 같은 규칙으로 거른다 (api/admin_api.dart sampleCatalogSearch).
out["admin.catalog.search"] = alice.call("admin.catalog.search", {"limit": 50})
rows, cur = [], None
while True:
    page = alice.call("admin.catalog.search", {"limit": 200, **({"cursor": cur} if cur else {})})
    rows += page["items"]
    cur = page["next_cursor"]
    if cur is None:
        break
out["admin.catalog.search:all"] = {**page, "total": len(rows), "items": rows}
for p in gw.policies:
    out["admin.policy.get:" + p["version"]] = alice.call("admin.policy.get", {"version": p["version"]})

# 사용기 검수 화면: 다른 샘플 숫자가 바뀌지 않게 따로 띄운 서버에서 미션을 켜고, 두 가구가 처음 20개를 마친 뒤 사용기를 쓴 것처럼 꾸민다 (AI 검수 없이 규칙 점수).
from aip_demo import missions  # noqa: E402

gw = Gateway(clock=Clock(START), extra_products=30)
alice = Admin(gw, seed.OPERATORS["demo-op-alice"])
gw.current_policy()["operational"]["reward"]["missions"] = {"enabled": True, "sample_pct": 0, "monthly_budget": 3_000_000}
real = sorted(gw.products)[:20]
VOICE = [
    (["가격", "늘 쓰던 것"], "대용량이라 한 달은 넉넉하게 써서 계속 사게 돼요", ["양"],
     "뚜껑이 잘 안 닫혀서 쓰다 보면 조금씩 흘러요", "리필 파우치가 따로 나오면 좋겠어요", "yes", "1m"),
    (["성분·원료", "추천·후기"], "아이가 피부가 예민해서 무향 제품을 찾다가 골랐어요", ["가격"],
     "다른 제품보다 이천 원 정도 비싸서 행사할 때만 사요", "작은 용량도 있으면 여행 갈 때 챙기기 좋겠어요", "unknown", "sometimes"),
    (["브랜드 믿음"], "부모님 집에서 쓰던 거라 자연스럽게 이어서 쓰고 있어요", ["향·맛"],
     "향이 예전보다 조금 진해진 것 같아서 아쉬워요", "향을 고를 수 있게 순한 버전이 나오면 좋겠어요", "yes", "3m"),
    (["행사·할인"], "마트 일 더하기 일 행사 때 처음 샀는데 생각보다 오래 버텼어요", ["포장·용기"],
     "비닐 포장을 뜯을 때 가위가 꼭 있어야 해서 번거로워요", "손으로 뜯기 쉬운 지퍼 포장이면 훨씬 편하겠어요", "yes", "2w"),
    (["용량", "디자인"], "주방 선반 높이에 딱 맞는 크기라 자리를 덜 차지해서 골랐어요", ["구하기 어려움"],
     "동네 마트에는 자주 품절이라 온라인으로만 사게 돼요", "정기 배송을 신청하면 조금 싸게 해 주면 좋겠어요", "unknown", "sometimes"),
    (["추천·후기"], "아파트 맘카페에서 설거지 거품이 오래 간다는 글 보고 샀어요", ["효과"],
     "기름기 많은 프라이팬은 두 번 씻어야 깨끗해져요", "기름때 전용으로 조금 더 강한 제품도 함께 나오면 좋겠어요", "no", "1m"),
]
for k, uid in enumerate(["usr_DEMOUSER01", "usr_SAMPLEMOM01"]):
    for i, pid in enumerate(real[:20]):
        rid = f"reg_MS{k}{i:04d}"
        at = START - timedelta(days=30) + timedelta(minutes=i)
        gw.registrations[rid] = {"registration_id": rid, "user_id": uid, "status": "approved", "product_id": pid,
                                 "images": [], "reward": {"status": "none"}, "created_at": at, "updated_at": at}
    gw.users.setdefault(uid, {"status": "active"})
    for i, pid in enumerate(real[:3]):
        wt, why, lt, lack, wish, rebuy, cycle = VOICE[k * 3 + i]
        missions.review_create(gw, uid, pid, {"why_tags": wt, "why": why, "lacking_tags": lt,
                                              "lacking": lack, "wish": wish,
                                              "rebuy": rebuy, "cycle": cycle}, f"sample-review-{k}-{i}")
# 두 건은 AI 점수가 애매해 사람 검수로 넘어간 것처럼 둔다.
for v, score in zip(sorted(gw.reviews.values(), key=lambda v: v["created_at"])[-2:], (58, 63)):
    v["status"], v["check"] = "pending_review", {"score": score, "reasons": ["구체적인 사용 장면이 적음"], "pii": False}

# 옵션 항목: 판매자들이 만든 새 항목 (3곳이 쓴 '향'은 승인 대기, 1곳만 쓴 '시즌'은 모으는 중)
from aip_demo import options  # noqa: E402

options.note_custom(gw, "household/paper/tissue", "slr_A", ["향"])
options.note_custom(gw, "household/paper/tissue", "slr_B", ["향"])
options.note_custom(gw, "household/paper/tissue", "slr_C", ["향"])
options.note_custom(gw, "fashion/clothing/top", "slr_A", ["시즌"])
out["admin.options.get"] = alice.call("admin.options.get", {})

out["admin.mission.review.list"] = alice.call("admin.mission.review.list", {})
out["admin.mission.review.list:approved"] = alice.call("admin.mission.review.list", {"status": "approved"})
out["admin.dashboard"]["counts"]["mission_reviews"] = out["admin.mission.review.list"]["stats"]["reviews"]["pending_review"]

dest = HERE.parent / "assets" / "sample_responses.json"
dest.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{dest.relative_to(HERE.parents[2])}: {len(out)}개 응답")
