#!/usr/bin/env python3
"""Resumable daily Groq teacher distiller for JA->KO manga lines (qwen/qwen3.8-27b)."""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from pathlib import Path

from batch_protocol import (
    build_batch_messages,
    load_completed_hashes,
    parse_batch_response,
)

DEFAULT_BASE_URL = "https://api.groq.com/openai/v1"
DEFAULT_MODEL = "qwen/qwen3.8-27b"


def _load_dotenv(env_path: Path | None) -> None:
    if env_path is None or not env_path.exists():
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


def load_groq_config(env_path: Path | None = None) -> dict:
    _load_dotenv(env_path or (Path(__file__).resolve().parent / ".env"))
    api_key = os.environ.get("GROQ_API_KEY", "").strip()
    if not api_key:
        raise RuntimeError("GROQ_API_KEY is not set (configure GitHub Secret or local tools/telemetry_etl/.env).")
    return {
        "api_key": api_key,
        "base_url": os.environ.get("GROQ_BASE_URL", DEFAULT_BASE_URL).strip() or DEFAULT_BASE_URL,
        "model": os.environ.get("GROQ_MODEL", DEFAULT_MODEL).strip() or DEFAULT_MODEL,
    }


def _is_rate_limit_error(exc: Exception) -> bool:
    status = getattr(exc, "status_code", None)
    if status == 429:
        return True
    name = type(exc).__name__.lower()
    msg = str(exc).lower()
    return "ratelimit" in name or "429" in msg or "rate limit" in msg or "tokens per day" in msg


class GroqChatClient:
    def __init__(self, api_key: str, base_url: str = DEFAULT_BASE_URL):
        from openai import OpenAI

        self._client = OpenAI(api_key=api_key, base_url=base_url)

    def chat_json(self, messages: list[dict], model: str) -> str:
        resp = self._client.chat.completions.create(
            model=model,
            messages=messages,
            temperature=0.2,
            max_tokens=4096,
        )
        return resp.choices[0].message.content or ""


def _read_pool(pool_path: Path) -> list[dict]:
    items: list[dict] = []
    with pool_path.open("r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
                if isinstance(obj, dict) and obj.get("id") and obj.get("src"):
                    items.append(obj)
            except json.JSONDecodeError:
                continue
    return items


def distill_pool_groq(
    pool_path: Path,
    out_path: Path,
    client,
    model: str = DEFAULT_MODEL,
    batch_size: int = 30,
    delay_sec: float = 4.0,
    max_batches: int | None = None,
) -> dict:
    completed = load_completed_hashes(out_path)
    all_items = _read_pool(pool_path)
    pending = [item for item in all_items if item["id"] not in completed]
    skipped = len(all_items) - len(pending)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    written = 0
    failed = 0
    batches_run = 0
    stopped_on_rate_limit = False

    with out_path.open("a", encoding="utf-8", newline="\n") as out_f:
        for start in range(0, len(pending), batch_size):
            if max_batches is not None and batches_run >= max_batches:
                break
            batch = pending[start : start + batch_size]
            messages = build_batch_messages(batch)
            try:
                raw_text = client.chat_json(messages, model=model)
            except Exception as exc:
                if _is_rate_limit_error(exc):
                    stopped_on_rate_limit = True
                    print("[groq] Daily/minute rate limit (429) reached; stopping cleanly with progress saved.")
                    break
                failed += len(batch)
                print(f"[groq] Batch error ({type(exc).__name__}); skipping batch and continuing.", file=sys.stderr)
                batches_run += 1
                if delay_sec > 0:
                    time.sleep(delay_sec)
                continue

            matched, unmatched = parse_batch_response(raw_text, batch)
            for row in matched:
                row["teacher"] = model
                out_f.write(json.dumps(row, ensure_ascii=False) + "\n")
                completed.add(row["id"])
                written += 1
            out_f.flush()
            failed += len(unmatched)
            batches_run += 1

            if delay_sec > 0 and (start + batch_size) < len(pending):
                if max_batches is None or batches_run < max_batches:
                    time.sleep(delay_sec)

    return {
        "total_pool": len(all_items),
        "skipped": skipped,
        "written": written,
        "failed": failed,
        "batches_run": batches_run,
        "stopped_on_rate_limit": stopped_on_rate_limit,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Resumable Groq JA->KO teacher batch distiller")
    parser.add_argument("--pool", type=Path, default=Path("tools/telemetry_etl/data/groq_pool.jsonl"))
    parser.add_argument("--out", type=Path, default=Path("tools/telemetry_etl/data/teacher_groq.jsonl"))
    parser.add_argument("--model", type=str, default="")
    parser.add_argument("--batch-size", type=int, default=30)
    parser.add_argument("--delay-sec", type=float, default=4.0)
    parser.add_argument("--max-batches", type=int, default=0, help="0 = unlimited until 429 or pool finished")
    args = parser.parse_args()

    cfg = load_groq_config()
    model = args.model.strip() or cfg["model"]
    client = GroqChatClient(api_key=cfg["api_key"], base_url=cfg["base_url"])
    max_batches = args.max_batches if args.max_batches > 0 else None

    summary = distill_pool_groq(
        pool_path=args.pool,
        out_path=args.out,
        client=client,
        model=model,
        batch_size=args.batch_size,
        delay_sec=args.delay_sec,
        max_batches=max_batches,
    )
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
