"""noddot.app/developers 문서와 llms.txt가 실제 MCP 도구 목록과 같은지 검사한다."""
from aip_demo import devdocs


def test_developer_docs_are_up_to_date():
    assert devdocs.main(["--check"]) == 0, "python -m aip_demo.devdocs 로 다시 만드세요"


def test_every_tool_is_documented():
    names = {t["name"] for t in devdocs.load_tools()}
    ref = devdocs.SITE / "developers" / "reference"
    listing = (ref / "index.html").read_text(encoding="utf-8")
    assert names and all((ref / f"{n}.html").exists() and f'href="{n}.html"' in listing for n in names)
    assert not any(n.startswith(("demo_", "app_")) for n in names), "공개 문서에는 에이전트 도구만"
