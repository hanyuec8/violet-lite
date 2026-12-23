#!/usr/bin/env python3
"""Merge Groq and Kaggle teacher JSONL outputs into ChatML SFT and DPO training datasets."""

from __future__ import annotations

import argparse
import hashlib
import json
import random
from collections import Counter
from pathlib import Path
from typing import Iterable

from batch_protocol import is_valid_translation
from export_r2_dataset import normalize_text, write_jsonl

SFT_SYSTEM_PROMPT = "일본어 만화 대사를 자연스러운 한국어로 번역하세요."


def apply_ocr_noise(src: str, rng: random.Random) -> str:
    """Inject light, realistic manga OCR spacing or ellipsis jitter."""
    if len(src) < 4:
        return src
    choice = rng.random()
    if choice < 0.5:
        pos = rng.randint(1, len(src) - 2)
        return src[:pos] + " " + src[pos:]
    if "…" in src:
        return src.replace("…", "...", 1)
    if "！" in src:
        return src.replace("！", "!", 1)
    return src + " "


def format_chatml_sft(src: str, tgt: str, source: str, item_id: str) -> dict:
    return {
        "id": item_id,
        "source": source,
        "messages": [
            {"role": "system", "content": SFT_SYSTEM_PROMPT},
            {"role": "user", "content": src},
            {"role": "assistant", "content": tgt},
        ],
    }


def build_sft_and_dpo_datasets(
    teacher_rows: Iterable[dict],
    rejected_by_id: dict[str, str] | None = None,
    eval_ratio: float = 0.02,
    ocr_upsample: int = 3,
    noise_ratio: float = 0.1,
    seed: int = 42,
) -> dict:
    rejected_map = rejected_by_id or {}
    rng = random.Random(seed)
    stats = Counter()
    seen: set[str] = set()

    sft_train: list[dict] = []
    sft_eval: list[dict] = []
    dpo_train: list[dict] = []

    for row in teacher_rows:
        stats["total_raw"] += 1
        item_id = str(row.get("id", "")).strip()
        src = normalize_text(str(row.get("src", "")))
        tgt = normalize_text(str(row.get("tgt", "")))
        source = str(row.get("source", "public")).strip().lower()

        if not item_id or not is_valid_translation(src, tgt):
            stats["dropped_invalid"] += 1
            continue
        if item_id in seen:
            stats["dropped_dup"] += 1
            continue
        seen.add(item_id)

        # Independent SHA-256 split so eval is uniform across shards and never leaks upsampled/noisy variants
        split_digest = hashlib.sha256(f"eval_split|{item_id}".encode("utf-8")).hexdigest()
        bucket = int(split_digest[:8], 16) / 0xFFFFFFFF

        is_eval = bucket < eval_ratio
        if is_eval:
            sft_eval.append(format_chatml_sft(src, tgt, source, item_id))
            stats["sft_eval"] += 1
            continue

        repeats = max(1, ocr_upsample) if source in {"r2", "ocr"} else 1
        for rep_idx in range(repeats):
            noisy_src = src
            if rep_idx > 0 and noise_ratio > 0 and rng.random() < noise_ratio:
                noisy_src = apply_ocr_noise(src, rng)
                stats["noise_augmented"] += 1
            elif rep_idx == 0 and source == "public" and noise_ratio > 0 and rng.random() < noise_ratio:
                noisy_src = apply_ocr_noise(src, rng)
                stats["noise_augmented"] += 1
            sft_train.append(format_chatml_sft(noisy_src, tgt, source, item_id))
            stats["sft_train"] += 1

        rej = normalize_text(rejected_map.get(item_id, ""))
        if rej and rej != tgt:
            dpo_train.append(
                {
                    "id": item_id,
                    "source": source,
                    "prompt": f"{SFT_SYSTEM_PROMPT}\n{src}",
                    "chosen": tgt,
                    "rejected": rej,
                }
            )
            stats["dpo_train"] += 1

    return {
        "sft_train": sft_train,
        "sft_eval": sft_eval,
        "dpo_train": dpo_train,
        "stats": dict(stats),
    }


def _iter_jsonl(paths: list[Path]) -> Iterable[dict]:
    for path in paths:
        if not path.exists():
            continue
        with path.open("r", encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                    if isinstance(obj, dict):
                        yield obj
                except json.JSONDecodeError:
                    continue


def main() -> None:
    parser = argparse.ArgumentParser(description="Merge teacher JSONL into SFT and DPO training sets")
    parser.add_argument("--teacher", type=Path, action="append", required=True, help="Teacher JSONL file(s)")
    parser.add_argument("--rejected", type=Path, action="append", default=[], help="Optional baseline/hard_cases JSONL")
    parser.add_argument("--eval-ratio", type=float, default=0.02)
    parser.add_argument("--ocr-upsample", type=int, default=3)
    parser.add_argument("--noise-ratio", type=float, default=0.1)
    parser.add_argument("--out-dir", type=Path, default=Path("tools/telemetry_etl/data/train"))
    args = parser.parse_args()

    rejected_by_id: dict[str, str] = {}
    for row in _iter_jsonl(args.rejected):
        rid = str(row.get("id", "")).strip()
        tgt = str(row.get("tgt", row.get("pred", ""))).strip()
        if rid and tgt:
            rejected_by_id[rid] = tgt

    res = build_sft_and_dpo_datasets(
        _iter_jsonl(args.teacher),
        rejected_by_id=rejected_by_id,
        eval_ratio=args.eval_ratio,
        ocr_upsample=args.ocr_upsample,
        noise_ratio=args.noise_ratio,
    )
    args.out_dir.mkdir(parents=True, exist_ok=True)
    write_jsonl(args.out_dir / "sft_train.jsonl", res["sft_train"])
    write_jsonl(args.out_dir / "sft_eval.jsonl", res["sft_eval"])
    write_jsonl(args.out_dir / "dpo_train.jsonl", res["dpo_train"])
    (args.out_dir / "dataset_stats.json").write_text(
        json.dumps(res["stats"], ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    print(json.dumps(res["stats"], ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
