#!/usr/bin/env python3
"""Build a deduplicated, length-filtered, disjointly sharded JA source pool for Groq and Kaggle."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from collections import Counter
from pathlib import Path
from typing import Iterable

from export_r2_dataset import normalize_text, write_jsonl

JA_SCRIPT_RE = re.compile(r"[\u3040-\u30ff\u4e00-\u9fff]")
SOURCE_PRIORITY = {"r2": 0, "ocr": 1, "public": 2}


def compute_src_hash(src: str) -> str:
    norm = normalize_text(src)
    return hashlib.sha256(f"ja2ko|{norm}".encode("utf-8")).hexdigest()


def is_manga_candidate(src: str, min_len: int = 2, max_len: int = 45) -> bool:
    norm = normalize_text(src)
    if len(norm) < min_len or len(norm) > max_len:
        return False
    return bool(JA_SCRIPT_RE.search(norm))


def build_and_shard_pool(
    records: Iterable[dict],
    max_lines: int = 200000,
    groq_ratio: float = 0.25,
    min_len: int = 2,
    max_len: int = 45,
) -> dict:
    stats = Counter()
    prioritized: list[tuple[int, int, str, str]] = []

    for idx, rec in enumerate(records):
        stats["total_raw"] += 1
        src = normalize_text(str(rec.get("src", "")))
        source = str(rec.get("source", "public")).strip().lower()
        if source not in SOURCE_PRIORITY:
            source = "public"
        if not is_manga_candidate(src, min_len=min_len, max_len=max_len):
            stats["dropped_filter"] += 1
            continue
        prioritized.append((SOURCE_PRIORITY[source], idx, src, source))

    prioritized.sort(key=lambda item: (item[0], item[1]))

    seen: set[str] = set()
    groq: list[dict] = []
    kaggle: list[dict] = []

    for _, _, src, source in prioritized:
        src_hash = compute_src_hash(src)
        if src_hash in seen:
            stats["dropped_dup"] += 1
            continue
        if len(seen) >= max_lines:
            stats["dropped_cap"] += 1
            continue
        seen.add(src_hash)
        entry = {"id": src_hash, "src": src, "source": source}
        bucket = int(src_hash[:8], 16) / 0xFFFFFFFF
        if bucket < groq_ratio:
            groq.append(entry)
            stats["shard_groq"] += 1
        else:
            kaggle.append(entry)
            stats["shard_kaggle"] += 1
        stats[f"source_{source}"] += 1
        stats["kept"] += 1

    return {"groq": groq, "kaggle": kaggle, "stats": dict(stats)}


def iter_jsonl_src(path: Path, source: str, field: str = "src") -> Iterable[dict]:
    if not path.exists():
        return
    with path.open("r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
                if isinstance(obj, dict) and field in obj:
                    yield {"src": obj[field], "source": source}
            except json.JSONDecodeError:
                continue


def iter_text_lines(path: Path, source: str) -> Iterable[dict]:
    if not path.exists():
        return
    with path.open("r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if line:
                yield {"src": line, "source": source}


def iter_hf_dataset_lines(dataset_name: str, split: str = "train", field: str = "ja", limit: int = 500000) -> Iterable[dict]:
    from datasets import load_dataset  # Lazy import so offline unit tests need no HF dependency

    ds = load_dataset(dataset_name, split=split, streaming=True)
    count = 0
    for row in ds:
        if count >= limit:
            break
        val = None
        if field in row and isinstance(row[field], str):
            val = row[field]
        elif "translation" in row and isinstance(row["translation"], dict):
            val = row["translation"].get(field)
        if val:
            yield {"src": val, "source": "public"}
            count += 1


def write_sharded_pools(
    records: Iterable[dict],
    out_dir: Path,
    max_lines: int = 200000,
    groq_ratio: float = 0.25,
    min_len: int = 2,
    max_len: int = 45,
) -> dict:
    res = build_and_shard_pool(
        records,
        max_lines=max_lines,
        groq_ratio=groq_ratio,
        min_len=min_len,
        max_len=max_len,
    )
    out_dir.mkdir(parents=True, exist_ok=True)
    write_jsonl(out_dir / "groq_pool.jsonl", res["groq"])
    write_jsonl(out_dir / "kaggle_pool.jsonl", res["kaggle"])
    (out_dir / "pool_summary.json").write_text(
        json.dumps(res["stats"], ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    return res["stats"]


def main() -> None:
    parser = argparse.ArgumentParser(description="Build sharded JA source pools for Groq and Kaggle")
    parser.add_argument("--r2-jsonl", type=Path, action="append", default=[], help="R2 exported ja2ko JSONL file(s)")
    parser.add_argument("--ocr-txt", type=Path, action="append", default=[], help="Local manga OCR plain-text line file(s)")
    parser.add_argument("--ocr-jsonl", type=Path, action="append", default=[], help="Local manga OCR JSONL file(s)")
    parser.add_argument("--public-txt", type=Path, action="append", default=[], help="Local public JA corpus text file(s)")
    parser.add_argument("--hf-dataset", type=str, default="", help="Optional Hugging Face dataset name (e.g. jesc)")
    parser.add_argument("--hf-field", type=str, default="ja", help="Field name in HF dataset")
    parser.add_argument("--hf-limit", type=int, default=500000, help="Max rows to stream from HF dataset")
    parser.add_argument("--max-lines", type=int, default=200000, help="Max total deduplicated lines across shards")
    parser.add_argument("--groq-ratio", type=float, default=0.25, help="Fraction of lines routed to groq_pool.jsonl")
    parser.add_argument("--min-len", type=int, default=2)
    parser.add_argument("--max-len", type=int, default=45)
    parser.add_argument("--out-dir", type=Path, default=Path("tools/telemetry_etl/data"))
    args = parser.parse_args()

    def _all_records() -> Iterable[dict]:
        for p in args.r2_jsonl:
            yield from iter_jsonl_src(p, "r2")
        for p in args.ocr_jsonl:
            yield from iter_jsonl_src(p, "ocr")
        for p in args.ocr_txt:
            yield from iter_text_lines(p, "ocr")
        for p in args.public_txt:
            yield from iter_text_lines(p, "public")
        if args.hf_dataset:
            yield from iter_hf_dataset_lines(args.hf_dataset, field=args.hf_field, limit=args.hf_limit)

    stats = write_sharded_pools(
        _all_records(),
        args.out_dir,
        max_lines=args.max_lines,
        groq_ratio=args.groq_ratio,
        min_len=args.min_len,
        max_len=args.max_len,
    )
    print(json.dumps(stats, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
