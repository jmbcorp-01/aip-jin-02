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
