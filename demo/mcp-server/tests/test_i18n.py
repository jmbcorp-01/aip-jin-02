"""서버가 만드는 알림 글을 사용자가 고른 언어로 (aip_demo/i18n.py)."""
import re
from datetime import datetime

import pytest

from aip_demo import auth, i18n, notify
from aip_demo.gateway import KST

from conftest import START

UID = "usr_DEMOUSER01"


def holes(s):
    return sorted(re.findall(r"\{\d+\}", s))


@pytest.mark.parametrize("key", list(i18n.MESSAGES))
def test_every_message_has_all_languages_and_same_holes(key):
    row = i18n.MESSAGES[key]
    assert set(row) == set(i18n.LANGS)
    for lang, s in row.items():
        assert holes(s) == holes(row["ko"]), (key, lang)
        if " · " in row["ko"]:
            assert " · " in s, (key, lang)  # 여러 알림 묶을 때 제품명을 이 구분자로 떼어 낸다


def test_won_matches_app_format():
    assert i18n.won("ko", 12500) == "12,500원"
    assert i18n.won("en", 12500) == "₩12,500"
    assert i18n.won("vi", 12500) == "12.500 ₩"
    assert i18n.won("id", 12500) == "₩12.500"
    assert i18n.won("ru", 12500) == "12\u00a0500\u00a0₩"
    assert i18n.won(None, 500) == "500원"


def test_language_set_and_me(gw):
    assert auth.me(gw, UID)["lang"] is None
    assert auth.language_set(gw, UID, "vi") == {"lang": "vi"}
    assert auth.me(gw, UID)["lang"] == "vi"
    with pytest.raises(Exception):
        auth.language_set(gw, UID, "xx")
    auth.language_set(gw, UID, None)  # 휴대폰 언어 따르기
    assert auth.me(gw, UID)["lang"] is None


def test_reorder_notice_in_users_language(gw):
    auth.language_set(gw, UID, "en")
    gw.clock.offset = datetime(2026, 12, 13, 9, 5, tzinfo=KST) - START
    notify.run_due(gw)
    item = notify.inbox_list(gw, UID)["items"][0]
    assert item["title"].startswith("Your assistant orders tomorrow · ")
    assert "₩" in item["body"] and "Tap to stop it." in item["body"]


# ---------------------------------------------------------------- 약관·FAQ 번역본

import hashlib
import json

from aip_demo import content


def test_translations_match_current_korean_source():
    """한국어 원문(약관 v1·방침 v1·기본 FAQ)이 바뀌면 번역을 다시 하고 SOURCE.json을 바꿔야 한다."""
    src = json.loads((content.I18N_DIR / "SOURCE.json").read_text(encoding="utf-8"))
    h = lambda b: hashlib.sha256(b).hexdigest()  # noqa: E731
    assert src["terms"] == h((content.LEGAL_DIR / "terms.html").read_bytes())
    assert src["privacy"] == h((content.LEGAL_DIR / "privacy.html").read_bytes())
    assert src["faq"] == h(json.dumps(content.DEFAULT_FAQ, ensure_ascii=False).encode())
    for lang in i18n.LANGS[1:]:
        faq = json.loads((content.I18N_DIR / lang / "faq.json").read_text(encoding="utf-8"))
        assert len(faq) == len(content.DEFAULT_FAQ)
        for (_, a), t in zip(content.DEFAULT_FAQ, faq):
            assert sorted(re.findall(r"\{\w+\}", a)) == sorted(re.findall(r"\{\w+\}", t["a"])), lang
        for doc in ("terms", "privacy"):
            ko = (content.LEGAL_DIR / f"{doc}.html").read_text(encoding="utf-8")
            tr = (content.I18N_DIR / lang / f"{doc}.html").read_text(encoding="utf-8")
            assert ko.count("<h2") == tr.count("<h2") and ko.count("<tr") == tr.count("<tr"), (lang, doc)


def test_faq_in_language_with_local_money(gw):
    c = content.content_get(gw, "en")
    assert c["faq"][0]["q"] == "When will I receive my rewards?"
    assert "₩" in c["faq"][0]["a"] and "{" not in c["faq"][0]["a"]
    assert content.content_get(gw)["faq"][0]["q"] == "리워드는 언제 들어오나요?"


def test_edited_faq_stays_korean(gw):
    c = content._state(gw)
    c["faq"][0]["a"] = "관제에서 고친 답"
    assert content.content_get(gw, "ja")["faq"][0]["q"] == "리워드는 언제 들어오나요?"
    assert content.content_get(gw, "ja")["faq"][1]["q"] != content.DEFAULT_FAQ[1][0]


def test_legal_page_translation_and_korean_prevails(gw):
    p = content.page(gw, "terms", lang="vi")
    assert '<html lang="vi">' in p and "Điều khoản sử dụng" in p
    assert "bản gốc tiếng Hàn được ưu tiên" in p and 'href="?lang=ko"' in p
    assert "제1조" not in p
    assert "제1조" in content.page(gw, "terms", lang="ko")
    assert "제1조" in content.page(gw, "terms", lang="xx")  # 모르는 언어는 한국어


def test_revised_legal_shows_korean_with_untranslated_note(gw):
    c = content._state(gw)
    v1 = c["docs"]["privacy"][0]
    c["docs"]["privacy"].append({**v1, "version": 2, "body": "<h2>바뀐 방침</h2>", "summary": "개정",
                                    "effective_at": "2026-12-01T00:00:00+09:00"})
    p = content.page(gw, "privacy", lang="en")
    assert "has not been translated yet" in p and "바뀐 방침" in p
    assert "Privacy Policy" in content.page(gw, "privacy", version=1, lang="en")
