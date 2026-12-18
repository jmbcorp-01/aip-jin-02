"""관제에서 고치는 앱 안내 글: 자주 묻는 질문, 공지사항, 사업자 정보, 이용약관·개인정보처리방침.

- 앱은 `content.get`으로 읽는다. FAQ 답변의 {starter_count} 같은 자리는 지금 리워드 정책 값으로 바꿔 준다.
- 약관·방침은 버전으로 쌓는다. 웹 주소(noddot.app/terms·/privacy)는 Caddy가 이 서버의 /legal/<doc>로 넘겨
  지금 버전을 보여 주고, 아래에 지난 버전 목록을 붙인다.
- 개정할 때 "알림"을 켜면: 공지사항에 개정 글이 자동으로 올라가고, 개정 전에 가입한 사람은 앱을 열 때
  팝업으로 한 번 본다(`legal.pending` → `legal.ack`). 대량 메일 발송은 아직 없음(투자 뒤).
"""
from __future__ import annotations

import html
import re
from datetime import datetime
from html.parser import HTMLParser
from pathlib import Path
from typing import Any

import json

from . import i18n
from .gateway import Gateway, invalid, new_id, not_found, ts

LEGAL_DIR = Path(__file__).parent / "legal"
# 번역본: legal/i18n/<lang>/{terms,privacy}.html, faq.json. 처음 버전(v1)과 기본 FAQ만 번역돼 있다.
# 관제에서 고친 글은 번역이 없으므로 한국어 그대로 보인다.
I18N_DIR = LEGAL_DIR / "i18n"
SITE = "https://noddot.app"
DOCS = {"terms": "이용약관", "privacy": "개인정보처리방침"}

COMPANY_FIELDS = [
    ("name", "상호"), ("ceo", "대표자"), ("biz_no", "사업자등록번호"), ("mail_order_no", "통신판매업 신고"),
    ("address", "주소"), ("email", "문의"),
]
DEFAULT_COMPANY = {
    "name": "주식회사 제이엠비코퍼레이션", "ceo": "서진호", "biz_no": "109-87-02378",
    "mail_order_no": "2022-고양일산동-1250",
    "address": "경기도 고양시 일산동구 중앙로1275번길 60-30, 401-104호(장항동, 라페스타B)",
    "email": "help@noddot.app",
}

# FAQ 답변에 쓸 수 있는 자리 (관제 화면에 안내)
FAQ_TOKENS = {
    "starter_count": "처음 등록 보너스 기준 개수",
    "starter_amount": "처음 등록 보너스 금액",
    "first_amount": "아무도 안 올린 제품 금액",
    "pending_days": "리워드 확인 기간(일)",
    "daily_limit": "하루 등록 한도",
    "referral_amount": "가족·친구 초대 금액",
    "base_slots": "기본 등록 칸(개)",
    "review_amount": "사용기 연구 감사 리워드",
    "slots_per_review": "사용기 1개당 여는 칸(개)",
    "level3_slots": "사용기를 모두 쓰면 여는 칸(개)",
}

DEFAULT_FAQ = [
    ("리워드는 언제 들어오나요?",
     "제품을 등록하면 확인을 거쳐 {pending_days}일 뒤 적립돼요. 확인 중인 등록은 홈의 \"할 일\"에서 볼 수 있어요. "
     "처음 {starter_count}개를 등록하면 {starter_amount}을 드려요."),
    ("같은 제품을 여러 번 찍어도 되나요?", "같은 사진이나 이미 등록한 제품은 리워드가 다시 쌓이지 않아요."),
    ("왜 휴대폰 번호가 필요한가요?",
     "한 사람이 여러 계정을 만들어 리워드를 받는 것을 막으려고 번호 하나에 계정 하나만 쓸 수 있게 해요. "
     "번호는 되돌릴 수 없게 바꾼 값과 끝 네 자리만 저장해요."),
    ("찍은 사진은 어디에 쓰이나요?",
     "제품 이름·용량·바코드를 읽는 데만 써요. 촬영 위치 같은 부가 정보는 받자마자 지워요. 자세한 내용은 개인정보처리방침에 있어요."),
    ("AI 비서 연결은 무엇인가요?",
     "내가 허락한 AI 비서가 등록한 제품을 보고 다시 살 때를 챙겨 줘요. 결제 한도와 연결 해제는 \"내 정보\"에서 바꿀 수 있어요."),
    ("등록 칸이 다 찼다고 나와요.",
     "처음 {base_slots}개를 등록하면 사용기 미션이 열려요. 등록한 제품의 사용기를 1개 쓸 때마다 {review_amount}과 "
     "등록 칸 {slots_per_review}개를 드리고, {base_slots}개를 모두 쓰면 칸 {level3_slots}개가 한 번에 열려요. "
     "사용기는 이름 없이 모아 제조사와 AI 비서에게 전해지고, 원문은 내가 켠 내 AI 비서에게만 가요."),
    ("탈퇴하면 어떻게 되나요?",
     "계정 정보와 올린 사진은 바로 지워지고, 남은 리워드는 사라져요. 부정 재가입을 막으려고 휴대폰 번호 해시값만 6개월 보관해요."),
]

DEFAULT_NOTICES = [
    ("2026-12-11T09:00:00+09:00", "개인정보처리방침 표기 보완 안내",
     "회원가입 때 받는 정보를 가입 방법(카카오·네이버·애플·구글)별로 목적, 필수/선택, 보유 기간과 함께 표로 정리했어요. 받는 정보는 바뀌지 않았어요."),
    ("2026-12-10T09:00:00+09:00", "nod. 서비스를 시작해요",
     "집에 있는 제품을 찍어 등록하면 리워드를 드리고, 떨어질 때쯤 다시 살 수 있게 챙겨 드려요."),
]

FIRST_VERSIONS = {
    "terms": ("2026-12-10T00:00:00+09:00", "처음 시행"),
    "privacy": ("2026-12-15T00:00:00+09:00",
                "카카오 가입자의 휴대폰 번호를 카카오에서 받지 않고 문자 인증으로 확인 (수집 항목 변경 없음)"),
}


def _state(gw: Gateway) -> dict:
    c = getattr(gw, "content", None)
    if c is None:
        c = gw.content = {
            "faq": [{"faq_id": new_id("faq"), "q": q, "a": a} for q, a in DEFAULT_FAQ],
            "notices": [{"notice_id": new_id("ntc"), "title": t, "body": b, "created_at": at, "pinned": False}
                        for at, t, b in DEFAULT_NOTICES],
            "company": dict(DEFAULT_COMPANY),
            "docs": {},
        }
    for doc, (at, summary) in FIRST_VERSIONS.items():
        if not c["docs"].get(doc):
            c["docs"][doc] = [{"version": 1, "effective_at": at, "published_at": at, "summary": summary,
                               "body": (LEGAL_DIR / f"{doc}.html").read_text(encoding="utf-8"),
                               "notify": False, "operator": "처음 등록"}]
    if not hasattr(gw, "legal_acks"):
        gw.legal_acks = {}  # user_id -> {doc: version}
    return c


# ------------------------------------------------------------------ 글 다듬기

_ALLOWED = {"h2", "h3", "h4", "p", "br", "ul", "ol", "li", "table", "thead", "tbody", "tr", "th", "td",
            "b", "strong", "em", "i", "u", "a", "span", "div", "small", "blockquote", "hr"}
_ATTRS = {"href", "rowspan", "colspan", "class"}


class _Clean(HTMLParser):
    """약관 본문 HTML에서 허용한 태그·속성만 남긴다 (스크립트·이벤트 속성·javascript: 링크 제거)."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.out: list[str] = []
        self.skip = 0

    def handle_starttag(self, tag: str, attrs: list) -> None:
        if tag in ("script", "style", "iframe", "object"):
            self.skip += 1
            return
        if tag not in _ALLOWED or self.skip:
            return
        kept = []
        for k, v in attrs:
            if k not in _ATTRS or v is None:
                continue
            if k == "href" and not re.match(r"^(https?:|mailto:|/|#)", v.strip(), re.I):
                continue
            kept.append(f' {k}="{html.escape(v, quote=True)}"')
        self.out.append(f"<{tag}{''.join(kept)}>")

    def handle_endtag(self, tag: str) -> None:
        if tag in ("script", "style", "iframe", "object"):
            self.skip = max(0, self.skip - 1)
            return
        if tag in _ALLOWED and tag != "br" and not self.skip:
            self.out.append(f"</{tag}>")

    def handle_data(self, data: str) -> None:
        if not self.skip:
            self.out.append(html.escape(data, quote=False))


def clean_html(src: str) -> str:
    p = _Clean()
    p.feed(src)
    p.close()
    return "".join(p.out).strip()


def _when(iso: str) -> datetime:
    return datetime.fromisoformat(iso)


def _date_ko(iso: str) -> str:
    d = _when(iso)
    return f"{d.year}년 {d.month}월 {d.day}일"


def _text(s: Any, field: str, limit: int) -> str:
    if not isinstance(s, str) or not s.strip():
        raise invalid(f"{field}을(를) 적어 주세요.")
    s = s.strip()
    if len(s) > limit:
        raise invalid(f"{field}은(는) {limit:,}자까지 쓸 수 있어요.")
    return s


# ------------------------------------------------------------------ 앱(사용자)

def _faq_values(gw: Gateway, lang: str = "ko") -> dict[str, str]:
    r = gw.reward_policy(gw.clock.now())
    st = r.get("starter_bonus") or {}
    first = (r.get("first_registration") or {}).get("amount", 0)
    ref = (r.get("referral_bonus") or {}).get("amount", 0)
    from . import missions
    mc = missions.cfg(gw)
    w = lambda n: i18n.won(lang, n)  # noqa: E731
    return {"starter_count": f"{st.get('count', 10)}", "starter_amount": w(st.get('amount', 0)),
            "first_amount": w(first), "pending_days": f"{r.get('pending_days', 7)}",
            "daily_limit": f"{r.get('daily_registration_limit', 20)}", "referral_amount": w(ref),
            "base_slots": f"{mc['base_slots']}", "review_amount": w(mc['review_amount']),
            "slots_per_review": f"{mc['slots_per_review']}", "level3_slots": f"{mc['level3_slots']}"}


def _fill(text: str, values: dict[str, str]) -> str:
    return re.sub(r"\{(\w+)\}", lambda m: values.get(m.group(1), m.group(0)), text)


def _doc_meta(doc: str, v: dict) -> dict:
    return {"doc": doc, "title": DOCS[doc], "version": v["version"], "effective_at": v["effective_at"],
            "published_at": v["published_at"], "summary": v["summary"], "url": f"{SITE}/{doc}"}


def current(gw: Gateway, doc: str, at: datetime | None = None) -> dict:
    """지금 시행 중인 버전 (시행일이 아직 안 온 개정은 건너뜀). 없으면 첫 버전."""
    vs = _state(gw)["docs"][doc]
    now = at or gw.clock.now()
    live = [v for v in vs if _when(v["effective_at"]) <= now]
    return live[-1] if live else vs[0]


def _translated_faq(lang: str) -> list[dict] | None:
    f = I18N_DIR / lang / "faq.json"
    return json.loads(f.read_text(encoding="utf-8")) if lang != "ko" and f.exists() else None


def _faq_in(lang: str, f: dict, tr: list[dict] | None) -> tuple[str, str]:
    """기본 FAQ를 그대로 쓰는 항목만 번역본으로. 관제에서 고치거나 새로 쓴 항목은 한국어."""
    if tr:
        for i, (q, a) in enumerate(DEFAULT_FAQ):
            if f["q"] == q and f["a"] == a and i < len(tr):
                return tr[i]["q"], tr[i]["a"]
    return f["q"], f["a"]


def content_get(gw: Gateway, lang: str | None = None) -> dict:
    c = _state(gw)
    lang = i18n.norm(lang)
    vals = _faq_values(gw, lang)
    tr = _translated_faq(lang)
    notices = sorted(c["notices"], key=lambda n: n["created_at"], reverse=True)
    notices = [n for n in notices if n.get("pinned")] + [n for n in notices if not n.get("pinned")]
    return {
        "faq": [{"faq_id": f["faq_id"], "q": q, "a": _fill(a, vals)} for f in c["faq"] for q, a in [_faq_in(lang, f, tr)]],
        "notices": [dict(n) for n in notices],
        "company": [{"key": k, "label": label, "value": c["company"].get(k, "")} for k, label in COMPANY_FIELDS],
        "docs": {doc: _doc_meta(doc, c["docs"][doc][-1]) for doc in DOCS},
    }


def legal_pending(gw: Gateway, uid: str) -> dict:
    """알림을 켜고 개정한 약관·방침 중, 이 사람이 가입한 뒤 나왔고 아직 확인하지 않은 최신 버전."""
    c = _state(gw)
    user = gw.users.get(uid) or {}
    joined = user.get("joined_at")
    acks = gw.legal_acks.get(uid, {})
    items = []
    for doc in DOCS:
        noted = [v for v in c["docs"][doc] if v.get("notify")]
        if not noted:
            continue
        v = noted[-1]
        if v["version"] <= acks.get(doc, 0):
            continue
        if isinstance(joined, datetime) and _when(v["published_at"]) <= joined:
            continue  # 개정 뒤에 가입한 사람은 가입할 때 새 버전에 동의함
        items.append(_doc_meta(doc, v))
    return {"items": items}


def legal_ack(gw: Gateway, uid: str, doc: str, version: int) -> dict:
    _state(gw)
    if doc not in DOCS:
        raise invalid("doc은 terms 또는 privacy 입니다.")
    mine = gw.legal_acks.setdefault(uid, {})
    mine[doc] = max(mine.get(doc, 0), int(version))
    return {"acked": True, "doc": doc, "version": mine[doc]}


# ------------------------------------------------------------------ 웹 페이지 (/legal/<doc>)

def _translated_body(doc: str, v: dict, lang: str) -> str | None:
    """번역본은 번역할 때 쓴 원문(legal/<doc>.html)과 지금 본문이 같을 때만 쓴다."""
    f = I18N_DIR / lang / f"{doc}.html"
    if lang == "ko" or not f.exists() or v["body"] != (LEGAL_DIR / f"{doc}.html").read_text(encoding="utf-8"):
        return None
    return f.read_text(encoding="utf-8")


def page(gw: Gateway, doc: str, version: int | None = None, lang: str | None = None) -> str:
    c = _state(gw)
    lang = i18n.norm(lang)
    if doc not in DOCS:
        raise not_found("문서를 찾을 수 없습니다.")
    vs = c["docs"][doc]
    v = next((x for x in vs if x["version"] == version), None) if version else current(gw, doc)
    if v is None:
        raise not_found("그 버전을 찾을 수 없습니다.")
    co = c["company"]
    css = (LEGAL_DIR / "style.css").read_text(encoding="utf-8")
    title = DOCS[doc]
    upcoming = [x for x in vs if _when(x["effective_at"]) > gw.clock.now()]
    sub = f"시행일: {_date_ko(v['effective_at'])}"
    if v["version"] > 1:
        sub += f" · 개정 내용: {html.escape(v['summary'])}"
    sub += f" · 운영: {html.escape(co.get('name', ''))}"
    notice = ""
    if upcoming and not version:
        u = upcoming[-1]
        notice = (f'<p class="sub"><b>개정 예정</b> · {_date_ko(u["effective_at"])}부터 새 {title}이 시행돼요 '
                  f'({html.escape(u["summary"])}). <a href="?v={u["version"]}">미리 보기</a></p>')
    history = "".join(
        f'<li><a href="?v={x["version"]}">{_date_ko(x["effective_at"])} 시행</a> · {html.escape(x["summary"])}</li>'
        for x in reversed(vs))
    other = "privacy" if doc == "terms" else "terms"
    body = v["body"]
    past = f'<h2>지난 버전</h2>\n<ul class="sub">{history}</ul>' 
    if lang != "ko":
        # 번역본: 맨 위에 "참고용, 한국어 원문 우선" + 원문 링크. 번역이 없는 버전은 그 안내와 한국어 원문.
        tr = _translated_body(doc, v, lang)
        q = f"?v={v['version']}&lang=ko" if version else "?lang=ko"
        note = i18n.legal_ui(lang, "banner") if tr else i18n.legal_ui(lang, "untranslated")
        notice = (f'<p class="sub lang-note"><b>{html.escape(note)}</b> '
                  f'<a href="{q}">{html.escape(i18n.legal_ui(lang, "original"))}</a></p>')
        if tr:
            body = tr
            title = i18n.legal_ui(lang, doc)
        sub = f"{html.escape(i18n.legal_ui(lang, 'effective'))}: {v['effective_at'][:10]}"
        past = ""  # 지난 버전 목록은 한국어 페이지에서
    foot = (f'{html.escape(co.get("name", ""))} · 대표 {html.escape(co.get("ceo", ""))} · '
            f'사업자등록번호 {html.escape(co.get("biz_no", ""))} · 통신판매업 신고 {html.escape(co.get("mail_order_no", ""))}<br>'
            f'{html.escape(co.get("address", ""))} · {html.escape(co.get("email", ""))} · '
            f'<a href="/{other}">{DOCS[other]}</a>')
    return f"""<!DOCTYPE html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · nod.</title>
<link rel="stylesheet" href="/fonts/pretendard/pretendard.css">
<style>
{css}</style>
</head>
<body>
<header><a class="logo" href="/">nod<b>.</b></a></header>

<h1>{title}</h1>
<p class="sub">{sub}</p>
{notice}
{body}

{past}

<footer>
  {foot}
</footer>
</body>
</html>
"""


# ------------------------------------------------------------------ 관제

def admin_view(gw: Gateway) -> dict:
    c = _state(gw)
    docs = {}
    for doc in DOCS:
        vs = c["docs"][doc]
        cur = current(gw, doc)
        docs[doc] = {
            "doc": doc, "title": DOCS[doc], "url": f"{SITE}/{doc}", "current_version": cur["version"],
            "latest": {k: vs[-1][k] for k in ("version", "effective_at", "published_at", "summary", "body", "notify")},
            "versions": [{k: v[k] for k in ("version", "effective_at", "published_at", "summary", "notify", "operator")}
                         for v in reversed(vs)],
        }
    return {
        "faq": [dict(f) for f in c["faq"]],
        "faq_tokens": [{"token": "{" + k + "}", "label": v} for k, v in FAQ_TOKENS.items()],
        "notices": sorted((dict(n) for n in c["notices"]), key=lambda n: n["created_at"], reverse=True),
        "company": [{"key": k, "label": label, "value": c["company"].get(k, "")} for k, label in COMPANY_FIELDS],
        "docs": docs,
    }


def faq_save(gw: Gateway, items: Any) -> dict:
    c = _state(gw)
    if not isinstance(items, list) or len(items) > 100:
        raise invalid("items는 질문 목록(100개까지)입니다.")
    old = {f["faq_id"]: f for f in c["faq"]}
    out = []
    for i, it in enumerate(items):
        if not isinstance(it, dict):
            raise invalid("질문 항목 형식이 틀렸습니다.")
        q = _text(it.get("q"), f"{i + 1}번 질문", 200)
        a = _text(it.get("a"), f"{i + 1}번 답변", 3000)
        fid = it.get("faq_id") if it.get("faq_id") in old else new_id("faq")
        out.append({"faq_id": fid, "q": q, "a": a})
    before = len(c["faq"])
    c["faq"] = out
    return {"before": before, "after": len(out)}


def notice_save(gw: Gateway, notice_id: str | None, title: Any, body: Any, pinned: bool) -> dict:
    c = _state(gw)
    t, b = _text(title, "제목", 120), _text(body, "내용", 5000)
    if notice_id:
        n = next((x for x in c["notices"] if x["notice_id"] == notice_id), None)
        if n is None:
            raise not_found("공지를 찾을 수 없습니다.")
        n.update(title=t, body=b, pinned=bool(pinned), updated_at=ts(gw.clock.now()))
        return n
    n = {"notice_id": new_id("ntc"), "title": t, "body": b, "created_at": ts(gw.clock.now()), "pinned": bool(pinned)}
    c["notices"].append(n)
    return n


def notice_delete(gw: Gateway, notice_id: str) -> dict:
    c = _state(gw)
    n = next((x for x in c["notices"] if x["notice_id"] == notice_id), None)
    if n is None:
        raise not_found("공지를 찾을 수 없습니다.")
    c["notices"].remove(n)
    return n


def company_save(gw: Gateway, values: Any) -> dict:
    c = _state(gw)
    if not isinstance(values, dict):
        raise invalid("values는 {항목: 값} 입니다.")
    keys = dict(COMPANY_FIELDS)
    changed = {}
    for k, v in values.items():
        if k not in keys:
            raise invalid(f"알 수 없는 항목: {k}")
        v = _text(v, keys[k], 200)
        if c["company"].get(k) != v:
            changed[k] = {"before": c["company"].get(k), "after": v}
            c["company"][k] = v
    return changed


def doc_publish(gw: Gateway, doc: str, body: Any, summary: Any, effective_at: Any, notify: bool,
                operator: str) -> dict:
    c = _state(gw)
    if doc not in DOCS:
        raise invalid("doc은 terms 또는 privacy 입니다.")
    s = _text(summary, "개정 내용 요약", 300)
    b = clean_html(_text(body, "본문", 200_000))
    if not b:
        raise invalid("본문이 비었습니다.")
    now = gw.clock.now()
    try:
        eff = datetime.fromisoformat(effective_at) if effective_at else now
    except (TypeError, ValueError):
        raise invalid("시행일 형식이 틀렸습니다 (예: 2026-12-24T00:00:00+09:00).") from None
    if eff.tzinfo is None:
        raise invalid("시행일에 시간대를 붙여 주세요 (예: +09:00).")
    vs = c["docs"][doc]
    v = {"version": vs[-1]["version"] + 1, "effective_at": ts(eff), "published_at": ts(now), "summary": s,
         "body": b, "notify": bool(notify), "operator": operator}
    vs.append(v)
    notice = None
    if notify:
        notice = notice_save(gw, None, f"{DOCS[doc]} 개정 안내 ({eff.month}월 {eff.day}일 시행)",
                             f"{DOCS[doc]}이 {_date_ko(v['effective_at'])}부터 바뀌어요.\n\n바뀌는 내용: {s}\n\n"
                             f"전문은 {SITE}/{doc} 에서 볼 수 있어요.", True)
    return {"version": v, "notice": notice}
