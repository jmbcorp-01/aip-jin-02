"""저장소의 schemas/<버전>/ 을 읽어 응답 객체를 검증한다."""
from __future__ import annotations

import json
from functools import lru_cache
from pathlib import Path

from jsonschema import Draft202012Validator, FormatChecker
from referencing import Registry, Resource

REPO_ROOT = Path(__file__).resolve().parents[3]
SCHEMA_DIR = REPO_ROOT / "schemas" / "v0.2"


@lru_cache(maxsize=1)
def _load() -> tuple[dict[str, dict], Registry]:
    schemas: dict[str, dict] = {}
    registry = Registry()
    for path in SCHEMA_DIR.glob("*.schema.json"):
        schema = json.loads(path.read_text(encoding="utf-8"))
        schemas[path.name.removesuffix(".schema.json")] = schema
        registry = registry.with_resource(schema["$id"], Resource.from_contents(schema))
    return schemas, registry


def validator(name: str) -> Draft202012Validator:
    schemas, registry = _load()
    return Draft202012Validator(schemas[name], registry=registry, format_checker=FormatChecker())


def errors(name: str, obj: dict) -> list[str]:
    """스키마 위반 목록. 비어 있으면 통과."""
    return [f"{list(e.absolute_path)}: {e.message}" for e in validator(name).iter_errors(obj)]


def response_errors(envelope: str, obj: dict) -> list[str]:
    """responses.schema.json의 $defs/<envelope>로 응답 봉투를 검증한다."""
    schemas, registry = _load()
    ref = {"$ref": schemas["responses"]["$id"] + "#/$defs/" + envelope}
    v = Draft202012Validator(ref, registry=registry, format_checker=FormatChecker())
    return [f"{list(e.absolute_path)}: {e.message}" for e in v.iter_errors(obj)]


def check(name: str, obj: dict) -> dict:
    problems = errors(name, obj)
    if problems:
        raise ValueError(f"{name} 스키마 위반: {problems}")
    return obj


def errors_def(schema: str, name: str, obj: dict) -> list[str]:
    """<schema>.schema.json의 $defs/<name>으로 검증한다 (예: admin.schema.json#/$defs/admin.dashboard)."""
    schemas, registry = _load()
    ref = {"$ref": schemas[schema]["$id"] + "#/$defs/" + name}
    v = Draft202012Validator(ref, registry=registry, format_checker=FormatChecker())
    return [f"{list(e.absolute_path)}: {e.message}" for e in v.iter_errors(obj)]
