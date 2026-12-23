#!/usr/bin/env python3
"""Offline translation quality metrics and optional Groq qwen/qwen3.8-27b holdout judge."""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path
from typing import Iterable

from batch_protocol import KANA_RE, is_valid_translation
from export_r2_dataset import normalize_text


def _has_kana_leak(tgt: str) -> bool:
    non_space = re.sub(r"\s+", "", normalize_text(tgt))
    if not non_space:
        return False
    return (len(KANA_RE.findall(non_space)) / len(non_space)) > 0.30


def evaluate_predictions(rows: Iterable[dict]) -> dict:
    count = 0
    valid = 0
    kana_leaks = 0
    ratio_sum = 0.0

    for row in rows:
        src = normalize_text(str(row.get("src", "")))
        pred = normalize_text(str(row.get("pred", row.get("tgt", ""))))
        if not src:
            continue
        count += 1
        if is_valid_translation(src, pred):
            valid += 1
        if _has_kana_leak(pred):
            kana_leaks += 1
        ratio_sum += len(pred) / max(1, len(src))

    if count == 0:
        return {"count": 0, "valid_rate": 0.0, "kana_leak_rate": 0.0, "avg_len_ratio": 0.0}

    return {
        "count": count,
        "valid_rate": round(valid / count, 4),
        "kana_leak_rate": round(kana_leaks / count, 4),
        "avg_len_ratio": round(ratio_sum / count, 4),
    }


def _iter_jsonl(path: Path) -> list[dict]:
    out: list[dict] = []
    with path.open("r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
                if isinstance(obj, dict):
                    out.append(obj)
            except json.JSONDecodeError:
                continue
    return out


def run_groq_judge(rows: list[dict], max_samples: int = 200) -> dict:
    from teacher_distill_groq import GroqChatClient, load_groq_config

    cfg = load_groq_config()
    client = GroqChatClient(api_key=cfg["api_key"], base_url=cfg["base_url"])
    sample = rows[:max_samples]
    scores: list[float] = []

    for i in range(0, len(sample), 20):
        chunk = sample[i : i + 20]
        payload = [
            {"id": idx, "ja": r.get("src", ""), "ko": r.get("pred", r.get("tgt", ""))}
            for idx, r in enumerate(chunk)
        ]
        msgs = [
            {
                "role": "system",
                "content": (
                    "Score each Japanese-to-Korean manga translation from 1 (broken) to 5 (natural native manga Korean). "
                    "Return ONLY a JSON array of objects: [{\"id\": int, \"score\": int}]."
                ),
            },
            {"role": "user", "content": json.dumps(payload, ensure_ascii=False)},
        ]
        raw = client.chat_json(msgs, model=cfg["model"])
        start = raw.find("[")
        end = raw.rfind("]")
        if start == -1 or end <= start:
            continue
        try:
            parsed = json.loads(raw[start : end + 1])
            for item in parsed:
                sc = float(item.get("score", 0))
                if 1.0 <= sc <= 5.0:
                    scores.append(sc)
        except (json.JSONDecodeError, TypeError, ValueError):
            continue

    avg = round(sum(scores) / len(scores), 3) if scores else 0.0
    return {"judged": len(scores), "avg_score_1_to_5": avg, "judge_model": cfg["model"]}


def main() -> None:
    parser = argparse.ArgumentParser(description="Evaluate JA->KO manga translation predictions")
    parser.add_argument("--preds", type=Path, required=True, help="JSONL with {src, pred} or {src, tgt}")
    parser.add_argument("--groq-judge", action="store_true", help="Optionally score up to 200 lines via Groq qwen3.8-27b")
    parser.add_argument("--max-judge", type=int, default=200)
    args = parser.parse_args()

    rows = _iter_jsonl(args.preds)
    result = {"offline": evaluate_predictions(rows)}
    if args.groq_judge:
        result["groq_judge"] = run_groq_judge(rows, max_samples=args.max_judge)
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
