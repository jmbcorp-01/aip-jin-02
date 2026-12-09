"""스키마와 예제를 검증한다.

examples/<버전>/<스키마이름>--<설명>.json 은 통과해야 하고,
response.<봉투이름>--<설명>.json 은 responses.schema.json의 $defs/<봉투이름>으로 검증하며,
examples/<버전>/invalid/ 아래 파일은 실패해야 한다.
"""
import json
import sys
from pathlib import Path

from jsonschema import Draft202012Validator, FormatChecker
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parent.parent


def load(path: Path):
    with path.open(encoding="utf-8") as f:
        return json.load(f)


def main() -> int:
    failures = 0
    for schema_dir in sorted((ROOT / "schemas").iterdir()):
        version = schema_dir.name
        schemas = {p.name: load(p) for p in schema_dir.glob("*.schema.json")}
        registry = Registry()
        for name, schema in schemas.items():
            Draft202012Validator.check_schema(schema)
            registry = registry.with_resource(schema["$id"], Resource.from_contents(schema))

        def validator_for(example: Path):
            stem = example.name.split("--")[0]
            if stem.startswith("response."):
                # response.<메서드 봉투>--설명.json → responses.schema.json#/$defs/<봉투>
                base = schemas.get("responses.schema.json")
                if base is None:
                    raise SystemExit(f"{example}: responses.schema.json 없음")
                schema = {"$ref": base["$id"] + "#/$defs/" + stem.removeprefix("response.")}
            else:
                schema_name = stem + ".schema.json"
                if schema_name not in schemas:
                    raise SystemExit(f"{example}: 스키마 {schema_name} 없음")
                schema = schemas[schema_name]
            return Draft202012Validator(schema, registry=registry, format_checker=FormatChecker())

        example_dir = ROOT / "examples" / version
        for example in sorted(example_dir.glob("*.json")):
            errors = list(validator_for(example).iter_errors(load(example)))
            if errors:
                failures += 1
                print(f"FAIL  {example.relative_to(ROOT)}")
                for e in errors:
                    print(f"      {list(e.absolute_path)}: {e.message}")
            else:
                print(f"ok    {example.relative_to(ROOT)}")
        for example in sorted((example_dir / "invalid").glob("*.json")):
            if list(validator_for(example).iter_errors(load(example))):
                print(f"ok    {example.relative_to(ROOT)} (거부됨)")
            else:
                failures += 1
                print(f"FAIL  {example.relative_to(ROOT)} (통과하면 안 됨)")
    print("모두 통과" if failures == 0 else f"{failures}건 실패")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
