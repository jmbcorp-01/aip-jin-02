"""우리 집 3D 공간 (aip_demo/space.py)."""
import pytest

from aip_demo import space
from aip_demo.gateway import Clock, Gateway, GatewayError

from conftest import START


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


def test_default_view(gw):
    v = space.view(gw, gw.user_id)
    assert v["space"]["preset"] == "home"
    assert [r["type"] for r in v["space"]["home"]["rooms"]] == ["study", "bath", "laundry", "living", "kitchen"]
    assert v["space"]["office"]["rooms"][3]["w"] == 2
    assert v["map"]["home"]["beauty"] == "bath" and v["fallback"]["office"] == "storage"


def test_room_for_longest_prefix_and_fallback(gw):
    rooms = ["bath", "kitchen", "laundry", "living", "study"]
    assert space.room_for(gw, "home", "household/kitchen/detergent", rooms) == "kitchen"
    assert space.room_for(gw, "home", "household/laundry/softener", rooms) == "laundry"
    assert space.room_for(gw, "home", "household/tissue", rooms) == "living"
    assert space.room_for(gw, "home", "beauty/new-thing", rooms) == "bath"
    assert space.room_for(gw, "home", "pets/food", rooms) == "living"  # 처음 보는 분류
    assert space.room_for(gw, "home", "beauty/x", ["kitchen", "study"]) == "kitchen"  # 욕실·거실 없으면 첫 방
    assert space.room_for(gw, "office", "beauty/x", ["restroom", "desk"]) == "restroom"


def test_admin_override_map(gw):
    gw.current_policy()["operational"]["space_map"] = {"home": {"health": "bath", "x": "nope"}}
    m = space.space_map(gw)
    assert m["home"] == {"health": "bath"}  # 고친 공간은 고친 표 전체 (없는 방은 버림)
    assert m["office"] == space.DEFAULT_MAP["office"]


def test_update_saves_each_preset(gw):
    home = space.fresh("home")
    home["rooms"][0]["name"] = "작업실"
    home["moves"] = {"prd_A": "bath", "prd_B": "nope"}
    v = space.update(gw, gw.user_id, {"preset": "office", "home": home})
    assert v["space"]["preset"] == "office"
    assert v["space"]["home"]["rooms"][0]["name"] == "작업실"
    assert v["space"]["home"]["moves"] == {"prd_A": "bath"}  # 없는 방으로 옮긴 건 버림
    assert space.view(gw, gw.user_id)["space"]["office"] == space.fresh("office")


@pytest.mark.parametrize("rooms, msg", [
    ([{"type": "bath", "name": "욕실", "c": 0, "r": 0}], "2~8"),
    ([{"type": "bath", "name": "욕실", "c": 0, "r": 0}, {"type": "desk", "name": "x", "c": 1, "r": 0}], "쓸 수 없는"),
    ([{"type": "bath", "name": "욕실", "c": 0, "r": 0}, {"type": "living", "name": "거실", "c": 2, "r": 0}], "자리"),
    ([{"type": "bath", "name": "욕실", "c": 0, "r": 0}, {"type": "living", "name": "거실", "c": 0, "r": 0}], "겹쳐"),
    ([{"type": "bath", "name": "아주아주긴이름입니다", "c": 0, "r": 0}, {"type": "living", "name": "거실", "c": 1, "r": 0}], "이름"),
])
def test_update_rejects_bad_layout(gw, rooms, msg):
    with pytest.raises(GatewayError) as e:
        space.update(gw, gw.user_id, {"home": {"rooms": rooms}})
    assert msg in str(e.value)


def test_reorder_list_has_category(gw):
    items = gw.reorder_list()["items"]
    assert items and all("/" in i["category"] or i["category"] for i in items)


# ------------------------------------------------ 표에 없는 분류는 AI가 방을 고른다 (aip_demo/space_ai.py)

def _add_product(gw, category, title="강아지 사료"):
    from aip_demo import categories
    categories.ensure(gw, category, ["반려동물", "사료"])
    gw.products["prd_pet"] = {"product_id": "prd_pet", "title": title, "category": {"internal": category}}


def test_unplaced_lists_only_categories_no_table_row_fits(gw):
    _add_product(gw, "pets/food")
    asked = {it["category"]: it for it in space.unplaced(gw)}
    assert set(asked) == {"pets", "pets/food"}  # beauty·household 등은 표에 있다
    assert asked["pets/food"]["names"] == ["반려동물", "사료"] and asked["pets/food"]["titles"] == ["강아지 사료"]


def test_ai_pick_used_when_table_has_no_row_and_table_wins_later(gw):
    _add_product(gw, "pets/food")
    space.ai_put(gw, ["pets", "pets/food"], {"pets/food": {"home": "veranda", "office": "pantry", "model": "m"}})
    assert space.room_for(gw, "home", "pets/food", ["living", "veranda"]) == "veranda"
    assert space.room_for(gw, "home", "pets/food", ["living", "kitchen"]) == "living"  # 그 방이 없으면 기본 방
    assert space.view(gw, gw.user_id)["map"]["office"]["pets/food"] == "pantry"
    row = next(r for r in space.admin_view(gw)["categories"] if r["category"] == "pets/food")
    assert row["home"] == {"room": "veranda", "by": None, "ai": True}
    # 답이 없던 분류(pets)는 한 시간 동안 다시 묻지 않는다, 답을 받은 분류도 다시 묻지 않는다
    assert space.unplaced(gw) == []
    gw.clock.advance(2 * 3600)
    assert [it["category"] for it in space.unplaced(gw)] == ["pets"]  # 한 시간 뒤 다시 묻는다
    # 관제 표에 넣으면 표가 이긴다
    gw.current_policy()["operational"]["space_map"] = {"home": {**space.DEFAULT_MAP["home"], "pets": "living"}}
    assert space.room_for(gw, "home", "pets/food", ["living", "veranda"]) == "living"
    assert "pets/food" not in space.view(gw, gw.user_id)["map"]["home"]
    assert space.view(gw, gw.user_id)["map"]["office"]["pets/food"] == "pantry"  # 사무실 표는 그대로라 AI 추천


def test_placer_drops_rooms_not_in_list():
    from aip_demo import space_ai
    out = space_ai.clean([{"category": "pets/food", "home": "veranda", "office": "garage"},
                          {"category": "toys", "home": "kids", "office": "lounge"},
                          {"category": "other", "home": "living", "office": "desk"}],
                         {"pets/food", "toys"}, space.ai_rooms(), "m")
    assert out == {"toys": {"home": "kids", "office": "lounge", "model": "m"}}


def test_claude_placer_parses_structured_answer():
    from types import SimpleNamespace
    from aip_demo import space_ai

    class FakeMessages:
        def parse(self, **kw):
            assert "pets/food" in kw["messages"][0]["content"] and kw["output_format"] is space_ai.Picks
            picks = space_ai.Picks(picks=[space_ai.Pick(category="pets/food", home="veranda", office="pantry")])
            return SimpleNamespace(parsed_output=picks, stop_reason="end_turn", model="claude-haiku-5-5")

    p = space_ai.ClaudePlacer(client=SimpleNamespace(messages=FakeMessages()), model="claude-haiku-5-5")
    got = p.place([{"category": "pets/food", "names": ["반려동물", "사료"], "titles": ["강아지 사료"]}], space.ai_rooms())
    assert got == {"pets/food": {"home": "veranda", "office": "pantry", "model": "claude-haiku-5-5"}}


def test_server_places_new_categories_after_response(gw):
    from starlette.testclient import TestClient
    from aip_demo.rpc_http import build_app

    class Placer:
        calls = []

        def place(self, items, rooms):
            self.calls.append([it["category"] for it in items])
            return {it["category"]: {"home": "veranda", "office": "storage", "model": "fake"} for it in items}

    placer = Placer()
    client = TestClient(build_app(gw, store=False, photo_store=False, space_placer=placer))
    _add_product(gw, "pets/food")
    client.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "space.get", "params": {}})
    assert placer.calls == [["pets", "pets/food"]]
    v = client.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "space.get", "params": {}}).json()["result"]
    assert v["map"]["home"]["pets/food"] == "veranda"
    assert placer.calls == [["pets", "pets/food"]]  # 한 번만 묻는다
