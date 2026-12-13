#!/usr/bin/env python3
"""Cloudflare R2 S3-compatible sync helper for distillation pools and teacher checkpoints."""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path


def _load_dotenv_if_present(env_path: Path) -> None:
    if not env_path.exists():
        return
    for raw in env_path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip().strip('"').strip("'")
        if k and k not in os.environ:
            os.environ[k] = v


def _make_s3_client():
    import boto3

    account_id = os.environ.get("R2_ACCOUNT_ID", "").strip()
    access_key = os.environ.get("R2_ACCESS_KEY_ID", "").strip()
    secret_key = os.environ.get("R2_SECRET_ACCESS_KEY", "").strip()
    if not (account_id and access_key and secret_key):
        raise RuntimeError(
            "Missing R2 credentials. Set R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, and R2_SECRET_ACCESS_KEY."
        )
    return boto3.client(
        "s3",
        endpoint_url=f"https://{account_id}.r2.cloudflarestorage.com",
        aws_access_key_id=access_key,
        aws_secret_access_key=secret_key,
        region_name="auto",
    )


def _count_valid_lines(path: Path) -> int:
    if not path.exists():
        return 0
    count = 0
    with path.open("r", encoding="utf-8", errors="replace") as f:
        for line in f:
            if line.strip():
                count += 1
    return count


def download_object(bucket: str, remote_key: str, local_path: Path, allow_missing: bool = False) -> bool:
    from botocore.exceptions import ClientError

    client = _make_s3_client()
    local_path.parent.mkdir(parents=True, exist_ok=True)
    try:
        client.download_file(bucket, remote_key, str(local_path))
        print(f"[r2] Downloaded s3://{bucket}/{remote_key} -> {local_path} ({_count_valid_lines(local_path)} lines)")
        return True
    except ClientError as exc:
        code = str(exc.response.get("Error", {}).get("Code", ""))
        if allow_missing and code in {"404", "NoSuchKey", "NotFound"}:
            print(f"[r2] Remote object s3://{bucket}/{remote_key} not found yet; starting fresh.")
            return False
        raise


def upload_object(bucket: str, local_path: Path, remote_key: str, min_lines: int = 1) -> bool:
    lines = _count_valid_lines(local_path)
    if lines < min_lines:
        print(f"[r2] Skip upload: {local_path} has {lines} lines (< {min_lines}).")
        return False
    client = _make_s3_client()
    client.upload_file(str(local_path), bucket, remote_key)
    print(f"[r2] Uploaded {local_path} ({lines} lines) -> s3://{bucket}/{remote_key}")
    return True


def status_object(bucket: str, remote_key: str, sample_tail: int = 3) -> None:
    import tempfile

    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td) / "check.jsonl"
        ok = download_object(bucket, remote_key, tmp, allow_missing=True)
        if not ok:
            print(json.dumps({"remote": remote_key, "exists": False, "lines": 0}, ensure_ascii=False))
            return
        rows = [line.strip() for line in tmp.read_text(encoding="utf-8", errors="replace").splitlines() if line.strip()]
        tail_samples = []
        for raw in rows[-sample_tail:]:
            try:
                obj = json.loads(raw)
                tail_samples.append({"src": obj.get("src"), "tgt": obj.get("tgt"), "source": obj.get("source")})
            except json.JSONDecodeError:
                continue
        print(
            json.dumps(
                {"remote": remote_key, "exists": True, "lines": len(rows), "tail_samples": tail_samples},
                ensure_ascii=False,
                indent=2,
            )
        )


def main() -> None:
    _load_dotenv_if_present(Path(__file__).resolve().parent / ".env")
    parser = argparse.ArgumentParser(description="Sync distillation pools and checkpoints with Cloudflare R2")
    sub = parser.add_subparsers(dest="cmd", required=True)

    default_bucket = os.environ.get("R2_BUCKET", "violet-translation-telemetry")

    p_dl = sub.add_parser("download")
    p_dl.add_argument("--bucket", default=default_bucket)
    p_dl.add_argument("--remote", required=True)
    p_dl.add_argument("--local", type=Path, required=True)
    p_dl.add_argument("--allow-missing", action="store_true")

    p_ul = sub.add_parser("upload")
    p_ul.add_argument("--bucket", default=default_bucket)
    p_ul.add_argument("--local", type=Path, required=True)
    p_ul.add_argument("--remote", required=True)
    p_ul.add_argument("--min-lines", type=int, default=1)

    p_st = sub.add_parser("status")
    p_st.add_argument("--bucket", default=default_bucket)
    p_st.add_argument("--remote", required=True)
    p_st.add_argument("--tail", type=int, default=3)

    args = parser.parse_args()
    if args.cmd == "download":
        download_object(args.bucket, args.remote, args.local, allow_missing=args.allow_missing)
    elif args.cmd == "upload":
        upload_object(args.bucket, args.local, args.remote, min_lines=args.min_lines)
    elif args.cmd == "status":
        status_object(args.bucket, args.remote, sample_tail=args.tail)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"[r2] Error: {exc}", file=sys.stderr)
        sys.exit(1)
