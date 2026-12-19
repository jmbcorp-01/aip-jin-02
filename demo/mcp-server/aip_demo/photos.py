"""사진 받기·저장: 앱이 `POST /upload`로 사진 바이트를 보내면 위치정보(EXIF)를 지우고 저장한 뒤 upload_ref를 준다.

처리 순서
1) 형식·크기 확인 (JPEG·PNG·WebP, 최대 AIP_PHOTO_MAX_MB, 기본 8MB)
2) 회전 정보만 반영하고 다시 JPEG로 저장 → EXIF(위치·기기 정보)가 모두 빠진다. 긴 변 최대 2000px.
3) 지각 해시(dHash 64비트): 같은 사진을 조금 자르거나 다시 저장해도 비슷한 값이 나온다. 다른 계정의 중복 사진 탐지에 씀.
4) 저장소: AIP_PHOTO_BUCKET(S3, 서울) → 없으면 AIP_PHOTO_DIR(서버 디스크) → 둘 다 없으면 사진 저장 안 함(데모: 아무 upload_ref 허용)

S3 키는 photos/YYYY/MM/<upload_ref>.jpg, 서버 쪽 암호화(SSE-S3). 공개 접근 없음.
"""
from __future__ import annotations

import io
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Protocol

from PIL import Image, ImageOps, UnidentifiedImageError

ALLOWED_TYPES = {"image/jpeg", "image/png", "image/webp"}
MAX_SIDE = 2000
# 해밍 거리(64비트 중). SAME 이하는 같은 사진을 다시 올린 것(바로 거절),
# DUPLICATE 이하는 비슷한 사진(같은 제품을 비슷한 각도로 찍은 정직한 사진일 수 있어 사람이 확인)
SAME_DISTANCE = 2
DUPLICATE_DISTANCE = 6

Image.MAX_IMAGE_PIXELS = 40_000_000  # 압축 폭탄 방지


class PhotoRejected(ValueError):
    pass


def max_bytes() -> int:
    return int(float(os.environ.get("AIP_PHOTO_MAX_MB", "8") or 8) * 1024 * 1024)


def clean(data: bytes) -> tuple[bytes, str, int, int]:
    """(EXIF 없는 JPEG, dHash 16진수, 너비, 높이)"""
    if len(data) > max_bytes():
        raise PhotoRejected("사진이 너무 큽니다.")
    try:
        img = Image.open(io.BytesIO(data))
        if img.format not in {"JPEG", "PNG", "WEBP"}:
            raise PhotoRejected("JPEG, PNG, WebP 사진만 받습니다.")
        img.load()
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as e:
        raise PhotoRejected("사진을 읽을 수 없습니다.") from e
    img = ImageOps.exif_transpose(img).convert("RGB")
    img.thumbnail((MAX_SIDE, MAX_SIDE))
    out = io.BytesIO()
    img.save(out, "JPEG", quality=88, optimize=True)  # exif 인자를 주지 않으면 메타데이터 없이 저장
    return out.getvalue(), dhash(img), img.width, img.height


def taken_at(data: bytes, fallback_offset_minutes: int | None = None) -> datetime | None:
    """사진 EXIF의 촬영 시각(DateTimeOriginal, 없으면 DateTimeDigitized). 지우기 전 원본에서 읽는다.
    시간대는 EXIF OffsetTimeOriginal → 앱이 알려 준 기기 시간대(분) → 한국 시간 순.
    카메라로 찍은 사진이 아니면(스크린숏·인터넷 이미지·편집본) 보통 None."""
    try:
        img = Image.open(io.BytesIO(data))
        exif = img.getexif()
        sub = exif.get_ifd(0x8769)
    except Exception:
        return None
    raw, off = sub.get(36867), sub.get(36881)
    if not raw:
        raw, off = sub.get(36868), sub.get(36882)
    if not isinstance(raw, str):
        return None
    try:
        at = datetime.strptime(raw.strip()[:19], "%Y:%m:%d %H:%M:%S")
    except ValueError:
        return None
    minutes = None
    if isinstance(off, str) and len(off.strip()) >= 6 and off.strip()[0] in "+-":
        try:
            sign = -1 if off.strip()[0] == "-" else 1
            h, m = off.strip()[1:6].split(":")
            minutes = sign * (int(h) * 60 + int(m))
        except ValueError:
            minutes = None
    if minutes is None:
        minutes = fallback_offset_minutes if fallback_offset_minutes is not None else 9 * 60
    if not -14 * 60 <= minutes <= 14 * 60:
        minutes = 9 * 60
    return at.replace(tzinfo=timezone(timedelta(minutes=minutes)))


def dhash(img: Image.Image) -> str:
    small = img.convert("L").resize((9, 8), Image.Resampling.LANCZOS)
    px = [small.getpixel((x, y)) for y in range(8) for x in range(9)]
    bits = 0
    for row in range(8):
        for col in range(8):
            bits = (bits << 1) | (px[row * 9 + col] > px[row * 9 + col + 1])
    return f"{bits:016x}"


def distance(a: str, b: str) -> int:
    return bin(int(a, 16) ^ int(b, 16)).count("1")


class PhotoStore(Protocol):
    def put(self, key: str, data: bytes) -> None: ...
    def get(self, key: str) -> bytes: ...
    def delete(self, key: str) -> None: ...
    def describe(self) -> str: ...


class S3PhotoStore:
    def __init__(self, bucket: str, region: str = "ap-northeast-2"):
        import boto3

        self.bucket = bucket
        self.s3 = boto3.client("s3", region_name=region)

    def describe(self) -> str:
        return f"s3://{self.bucket}"

    def put(self, key: str, data: bytes) -> None:
        self.s3.put_object(Bucket=self.bucket, Key=key, Body=data, ContentType="image/jpeg",
                           ServerSideEncryption="AES256")

    def get(self, key: str) -> bytes:
        return self.s3.get_object(Bucket=self.bucket, Key=key)["Body"].read()

    def delete(self, key: str) -> None:
        self.s3.delete_object(Bucket=self.bucket, Key=key)


class DirPhotoStore:
    def __init__(self, root: str | Path):
        self.root = Path(root)

    def describe(self) -> str:
        return f"dir:{self.root}"

    def _path(self, key: str) -> Path:
        p = (self.root / key).resolve()
        if self.root.resolve() not in p.parents:
            raise ValueError("잘못된 키")
        return p

    def put(self, key: str, data: bytes) -> None:
        p = self._path(key)
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)

    def get(self, key: str) -> bytes:
        return self._path(key).read_bytes()

    def delete(self, key: str) -> None:
        self._path(key).unlink(missing_ok=True)


def photo_store_from_env() -> PhotoStore | None:
    if bucket := os.environ.get("AIP_PHOTO_BUCKET", "").strip():
        return S3PhotoStore(bucket, os.environ.get("AWS_REGION", "ap-northeast-2"))
    if d := os.environ.get("AIP_PHOTO_DIR", "").strip():
        return DirPhotoStore(d)
    return None


def key_for(upload_ref: str, at: datetime) -> str:
    return f"photos/{at:%Y/%m}/{upload_ref}.jpg"
