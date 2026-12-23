#!/usr/bin/env python3
"""Shared batch prompt protocol, JSON response parser, quality validator, and crash-safe resume loader."""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

from export_r2_dataset import normalize_text

KANA_RE = re.compile(r"[\u3040-\u30ff]")
REPEAT_LOOP_RE = re.compile(r"(.{2,8}?)\1{4,}")
CODE_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)

SYSTEM_PROMPT = (
    "You are a professional Japanese-to-Korean manga translator. "
    "Translate each Japanese speech-bubble line into natural, idiomatic Korean manga dialogue. "
    "Preserve speaker tone, honorifics (반말/존댓말), emotional nuance, and ellipsis. "
    "If a line has obvious OCR typos or awkward spacing, infer the intended Japanese from context and translate cleanly. "
    "Return ONLY a valid JSON array of objects with exact keys \"id\" (integer) and \"ko\" (string). "
    "Do not include explanations, notes, or extra keys."
)


def build_batch_messages(items: list[dict]) -> list[dict]:
    payload = [{"id": idx, "ja": item["src"]} for idx, item in enumerate(items)]
    user_text = (
        "Translate all items in this JSON array from Japanese to natural Korean manga dialogue:\n"
        + json.dumps(payload, ensure_ascii=False)
    )
    return [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": user_text},
    ]


def is_valid_translation(src: str, tgt: str) -> bool:
    norm_src = normalize_text(src)
    norm_tgt = normalize_text(tgt)
    if not norm_tgt:
        return False
    if norm_tgt == norm_src:
        return False
    # Reject runaway generations
    if len(norm_tgt) > max(24, len(norm_src) * 4):
        return False
    # Reject repetitive loop garbage (e.g. "네네네네네..." or "가나가나가나가나...")
    if REPEAT_LOOP_RE.search(norm_tgt):
        return False
    # Reject untranslated Japanese kana leak (>30% Hiragana/Katakana)
    non_space = re.sub(r"\s+", "", norm_tgt)
    if non_space:
        kana_count = len(KANA_RE.findall(non_space))
        if (kana_count / len(non_space)) > 0.30:
            return False
    return True


def _extract_json_array(raw_text: str) -> list | None:
    text = raw_text.strip()
    fence = CODE_FENCE_RE.search(text)
    if fence:
        text = fence.group(1).strip()
    try:
        parsed = json.loads(text)
        if isinstance(parsed, list):
            return parsed
        if isinstance(parsed, dict):
            for key in ("translations", "items", "data", "results"):
                if isinstance(parsed.get(key), list):
                    return parsed[key]
    except json.JSONDecodeError:
        pass

    start = text.find("[")
    end = text.rfind("]")
    if start != -1 and end > start:
        try:
            parsed = json.loads(text[start : end + 1])
            if isinstance(parsed, list):
                return parsed
        except json.JSONDecodeError:
            return None
    return None


def parse_batch_response(raw_text: str, items: list[dict]) -> tuple[list[dict], list[dict]]:
    parsed = _extract_json_array(raw_text)
    if not parsed:
        return [], list(items)

    matched: list[dict] = []
    matched_indices: set[int] = set()

    for entry in parsed:
        if not isinstance(entry, dict):
            continue
        raw_id = entry.get("id")
        try:
            idx = int(raw_id)
        except (TypeError, ValueError):
            continue
        if idx < 0 or idx >= len(items) or idx in matched_indices:
            continue
        tgt = normalize_text(str(entry.get("ko", "")))
        src_item = items[idx]
        if not is_valid_translation(src_item["src"], tgt):
            continue
        matched_indices.add(idx)
        matched.append(
            {
                "id": src_item["id"],
                "src": src_item["src"],
                "tgt": tgt,
                "source": src_item.get("source", "public"),
            }
        )

    unmatched = [item for idx, item in enumerate(items) if idx not in matched_indices]
    return matched, unmatched


def load_completed_hashes(jsonl_path: Path) -> set[str]:
    completed: set[str] = set()
    if not jsonl_path.exists():
        return completed
    with jsonl_path.open("r", encoding="utf-8", errors="replace") as f:
        for line_no, raw_line in enumerate(f, start=1):
            line = raw_line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
                if isinstance(obj, dict) and obj.get("id"):
                    completed.add(str(obj["id"]))
            except json.JSONDecodeError:
                print(
                    f"[warn] Skipping malformed JSONL line {line_no} in {jsonl_path}",
                    file=sys.stderr,
                )
                continue
    return completed
