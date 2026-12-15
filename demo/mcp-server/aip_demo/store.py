"""게이트웨이 상태 저장: 배포·재시작해도 데이터가 남게 한다.

베타 단계의 저장 방식은 "상태 스냅숏"입니다. 게이트웨이(메모리 상태 전체)를 바이트로 묶어
바뀌었을 때만 저장소에 씁니다. 서버 한 대·프로세스 하나라 이 방식으로 충분하고, 데이터가 커지면
(투자 후 2단계) 표 단위 저장으로 바꿉니다.

저장소 고르기 (환경 변수):
- AIP_DATABASE_URL: PostgreSQL. 스냅숏을 최근 AIP_STATE_KEEP개(기본 200)까지 남겨 되돌릴 수 있다.
- AIP_STATE_FILE: 파일 하나 (서버 디스크의 Docker 볼륨). 쓰기 전 파일은 .prev로 하나 남긴다.
- 둘 다 없으면 저장하지 않는다(로컬 데모·테스트).

형식이 바뀌어 읽을 수 없는 스냅숏을 만나면 서버를 띄우지 않는다. 새 데이터로 덮어써 옛 데이터를
잃는 것보다 멈추는 편이 낫기 때문이다. 일부러 처음부터 시작하려면 AIP_STATE_RESET=1.
"""
from __future__ import annotations

import asyncio
import hashlib
import logging
import os
import pickle
import threading
import time
from pathlib import Path
from typing import Protocol

log = logging.getLogger("aip.store")

# 스냅숏 형식 버전. 게이트웨이 상태 구조를 바꾸면(필드 이름 변경·삭제 등) 올리고 MIGRATIONS에 변환을 추가한다.
STATE_VERSION = 1
# 옛 버전 → 다음 버전으로 바꾸는 함수 (state dict를 받아 고친다)
MIGRATIONS: dict[int, callable] = {}


class StateError(RuntimeError):
    """저장된 상태를 읽을 수 없음. 서버를 띄우지 않는다."""


class Store(Protocol):
    def load(self) -> bytes | None: ...
    def save(self, blob: bytes) -> None: ...
    def describe(self) -> str: ...


class FileStore:
    def __init__(self, path: str | Path):
        self.path = Path(path)

    def describe(self) -> str:
        return f"file:{self.path}"

    def load(self) -> bytes | None:
        return self.path.read_bytes() if self.path.exists() else None

    def save(self, blob: bytes) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(self.path.suffix + ".tmp")
        tmp.write_bytes(blob)
        with open(tmp, "rb") as f:
            os.fsync(f.fileno())
        if self.path.exists():
            os.replace(self.path, self.path.with_suffix(self.path.suffix + ".prev"))
        os.replace(tmp, self.path)


class PostgresStore:
    """gateway_snapshots 표에 스냅숏을 쌓고, 최근 keep개만 남긴다."""

    DDL = """
    CREATE TABLE IF NOT EXISTS gateway_snapshots (
        id BIGSERIAL PRIMARY KEY,
        saved_at TIMESTAMPTZ NOT NULL DEFAULT now(),
        state_version INT NOT NULL,
        sha256 TEXT NOT NULL,
        size_bytes INT NOT NULL,
        data BYTEA NOT NULL
    )"""

    fallback: "Store | None" = None

    def __init__(self, url: str, keep: int = 200):
        import psycopg  # 필요할 때만 (로컬 데모는 설치 안 해도 됨)

        self._psycopg = psycopg
        self.url = url
        self.keep = max(1, keep)
        with self._connect() as conn:
            conn.execute(self.DDL)

    def _connect(self):
        return self._psycopg.connect(self.url, connect_timeout=10)

    def describe(self) -> str:
        info = self._psycopg.conninfo.conninfo_to_dict(self.url)
        return f"postgres:{info.get('host', '')}/{info.get('dbname', '')}"

    def load(self) -> bytes | None:
        with self._connect() as conn:
            row = conn.execute("SELECT data FROM gateway_snapshots ORDER BY id DESC LIMIT 1").fetchone()
        return bytes(row[0]) if row else None

    def save(self, blob: bytes) -> None:
        digest = hashlib.sha256(blob).hexdigest()
        with self._connect() as conn:
            conn.execute(
                "INSERT INTO gateway_snapshots (state_version, sha256, size_bytes, data) VALUES (%s, %s, %s, %s)",
                (STATE_VERSION, digest, len(blob), blob))
            conn.execute(
                "DELETE FROM gateway_snapshots WHERE id <= "
                "(SELECT id FROM gateway_snapshots ORDER BY id DESC OFFSET %s LIMIT 1)", (self.keep,))


def store_from_env() -> Store | None:
    url = os.environ.get("AIP_DATABASE_URL", "").strip()
    path = os.environ.get("AIP_STATE_FILE", "").strip()
    if url:
        pg = PostgresStore(url, keep=int(os.environ.get("AIP_STATE_KEEP", "200") or 200))
        # 파일에 저장하던 서버에 DB를 붙이면, DB가 비어 있을 때 첫 시작에 파일 데이터를 옮겨 온다
        pg.fallback = FileStore(path) if path else None
        return pg
    if path:
        return FileStore(path)
    return None


# ---------------------------------------------------------------- 게이트웨이 ↔ 바이트

def dump(gw) -> bytes:
    from .gateway import GW_LOCK
    with GW_LOCK:  # MCP 도구 스레드가 바꾸는 중에 저장하지 않게
        return pickle.dumps({"state_version": STATE_VERSION, "gateway": gw.__dict__},
                            protocol=pickle.HIGHEST_PROTOCOL)


def restore(gw, blob: bytes) -> None:
    """blob의 상태를 gw에 덮어쓴다. 읽을 수 없으면 StateError."""
    try:
        snap = pickle.loads(blob)
        version = snap["state_version"]
        state = snap["gateway"]
    except Exception as e:  # noqa: BLE001 - 어떤 이유든 읽을 수 없으면 멈춘다
        raise StateError(f"저장된 상태를 읽을 수 없습니다: {e!r}") from e
    if version > STATE_VERSION:
        raise StateError(f"저장된 상태({version})가 이 코드({STATE_VERSION})보다 새 버전입니다.")
    while version < STATE_VERSION:
        if version not in MIGRATIONS:
            raise StateError(f"상태 버전 {version} → {version + 1} 변환이 없습니다.")
        MIGRATIONS[version](state)
        version += 1
    # 덮어쓰기만 한다(지우지 않음): 코드에 새로 생긴 속성은 생성자가 만든 기본값이 남는다
    gw.__dict__.update(state)


class Persistence:
    """바뀐 상태만 저장한다. 직렬화는 이벤트 루프 스레드에서(요청 처리와 겹치지 않게),
    느린 쓰기(DB·디스크)는 별도 스레드에서 한다."""

    def __init__(self, gw, store: Store):
        self.gw = gw
        self.store = store
        self._last_digest: str | None = None
        self._write_lock = threading.Lock()
        self.saves = 0
        self.last_saved_at: float | None = None  # 마지막으로 저장에 성공한 시각 (time.time)
        self.failing_since: float | None = None  # 저장이 계속 실패하기 시작한 시각, 성공하면 None

    def load_into_gateway(self) -> bool:
        """저장된 상태가 있으면 gw에 올리고 True. 없으면 False(새로 시작)."""
        blob = self.store.load()
        fallback = getattr(self.store, "fallback", None)
        if blob is None and fallback is not None and (blob := fallback.load()) is not None:
            log.info("DB가 비어 있어 %s 의 데이터를 옮깁니다", fallback.describe())
            restore(self.gw, blob)
            self._last_digest = None  # 시작하자마자 DB에 저장
            return True
        if blob is None:
            log.info("저장된 상태 없음, 새로 시작 (%s)", self.store.describe())
            return False
        if os.environ.get("AIP_STATE_RESET") == "1":
            log.warning("AIP_STATE_RESET=1: 저장된 상태를 무시하고 새로 시작합니다 (%s)", self.store.describe())
            return False
        restore(self.gw, blob)
        self._last_digest = hashlib.sha256(blob).hexdigest()
        log.info("저장된 상태를 불러왔습니다 (%s, %d bytes)", self.store.describe(), len(blob))
        return True

    def snapshot_if_changed(self) -> bytes | None:
        blob = dump(self.gw)
        digest = hashlib.sha256(blob).hexdigest()
        if digest == self._last_digest:
            return None
        self._last_digest = digest
        return blob

    def write(self, blob: bytes) -> None:
        with self._write_lock:
            try:
                self.store.save(blob)
            except Exception:
                self.failing_since = self.failing_since or time.time()
                raise
            self.saves += 1
            self.last_saved_at = time.time()
            self.failing_since = None

    def health(self) -> dict:
        """감시용: 저장이 60초 넘게 계속 실패하면 ok False."""
        now = time.time()
        failing = self.failing_since is not None and now - self.failing_since > 60
        # 공개 상태(GET /)에 나가므로 DB 주소·파일 경로는 빼고 종류만 (자세한 값은 서버 로그에)
        return {"ok": not failing, "store": self.store.describe().split(":", 1)[0], "saves": self.saves,
                "last_saved_ago_s": None if self.last_saved_at is None else round(now - self.last_saved_at),
                "failing_for_s": None if self.failing_since is None else round(now - self.failing_since)}

    def save_now(self) -> bool:
        blob = self.snapshot_if_changed()
        if blob is None:
            return False
        try:
            self.write(blob)
        except Exception:
            self._last_digest = None  # 다음 번에 다시 시도
            raise
        return True

    async def run(self, interval: float = 2.0) -> None:
        """interval초마다 바뀐 상태를 저장한다. 실패하면 기록하고 다음 주기에 다시 시도."""
        while True:
            await asyncio.sleep(interval)
            blob = self.snapshot_if_changed()
            if blob is None:
                continue
            try:
                await asyncio.to_thread(self.write, blob)
            except Exception:  # noqa: BLE001
                self._last_digest = None
                log.exception("상태 저장 실패 (%s), 다음 주기에 다시 시도", self.store.describe())
