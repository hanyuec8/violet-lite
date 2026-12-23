#!/usr/bin/env python3
"""Kaggle T4 x2 pre-quantized 4-bit vLLM batch teacher runner (PC-off Save & Run All)."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

# Allow running either from repo root or from inside tools/telemetry_etl/kaggle/
_ETL_DIR = Path(__file__).resolve().parent.parent
if str(_ETL_DIR) not in sys.path:
    sys.path.insert(0, str(_ETL_DIR))

from batch_protocol import (
    build_batch_messages,
    load_completed_hashes,
    parse_batch_response,
)

DEFAULT_KAGGLE_MODEL = "Qwen/Qwen3-30B-A3B-GPTQ-Int4"


def build_vllm_engine_kwargs(
    model_id: str = DEFAULT_KAGGLE_MODEL,
    tensor_parallel_size: int = 2,
    max_model_len: int = 2048,
    gpu_memory_utilization: float = 0.90,
) -> dict:
    return {
        "model": model_id,
        "tensor_parallel_size": tensor_parallel_size,
        "dtype": "half",
        "max_model_len": max_model_len,
        "gpu_memory_utilization": gpu_memory_utilization,
        "enforce_eager": True,
        "trust_remote_code": True,
    }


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


def run_kaggle_batch_distill(
    pool_path: Path,
    out_path: Path,
    generate_fn,
    model_id: str = DEFAULT_KAGGLE_MODEL,
    batch_size: int = 30,
    chunk_size: int = 16,
    max_lines: int | None = None,
    on_chunk_saved=None,
) -> dict:
    completed = load_completed_hashes(out_path)
    all_items = _read_pool(pool_path)
    pending = [item for item in all_items if item["id"] not in completed]
    skipped = len(all_items) - len(pending)
    if max_lines is not None and max_lines > 0:
        pending = pending[:max_lines]

    batches = [pending[i : i + batch_size] for i in range(0, len(pending), batch_size)]
    out_path.parent.mkdir(parents=True, exist_ok=True)
    written = 0
    failed = 0

    with out_path.open("a", encoding="utf-8", newline="\n") as out_f:
        for c_start in range(0, len(batches), chunk_size):
            chunk_batches = batches[c_start : c_start + chunk_size]
            prompts = [build_batch_messages(b) for b in chunk_batches]
            outputs = generate_fn(prompts)
            for batch, raw_text in zip(chunk_batches, outputs):
                matched, unmatched = parse_batch_response(raw_text, batch)
                for row in matched:
                    row["teacher"] = model_id
                    out_f.write(json.dumps(row, ensure_ascii=False) + "\n")
                    completed.add(row["id"])
                    written += 1
                failed += len(unmatched)
            out_f.flush()
            if on_chunk_saved is not None:
                on_chunk_saved(written=written, out_path=out_path)

    return {
        "total_pool": len(all_items),
        "skipped": skipped,
        "written": written,
        "failed": failed,
    }


def _make_vllm_generator(model_id: str, tensor_parallel_size: int, max_model_len: int):
    from vllm import LLM, SamplingParams

    engine = LLM(**build_vllm_engine_kwargs(model_id, tensor_parallel_size, max_model_len))
    tokenizer = engine.get_tokenizer()
    sampling = SamplingParams(temperature=0.2, max_tokens=2048)

    def _generate(message_batches: list[list[dict]]) -> list[str]:
        rendered = [
            tokenizer.apply_chat_template(
                msgs,
                tokenize=False,
                add_generation_prompt=True,
                enable_thinking=False,
            )
            for msgs in message_batches
        ]
        results = engine.generate(rendered, sampling)
        return [r.outputs[0].text if r.outputs else "" for r in results]

    return _generate


def main() -> None:
    parser = argparse.ArgumentParser(description="Kaggle T4 x2 pre-quantized 4-bit vLLM batch teacher")
    parser.add_argument("--pool", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--model", type=str, default=DEFAULT_KAGGLE_MODEL)
    parser.add_argument("--tp", type=int, default=2)
    parser.add_argument("--max-model-len", type=int, default=2048)
    parser.add_argument("--batch-size", type=int, default=30)
    parser.add_argument("--chunk-size", type=int, default=16)
    parser.add_argument("--max-lines", type=int, default=0, help="Set e.g. 60 for a quick smoke test; 0 = all pending")
    parser.add_argument("--r2-remote", type=str, default="", help="Optional R2 key to upload checkpoint after each chunk")
    parser.add_argument("--r2-bucket", type=str, default="violet-translation-telemetry")
    args = parser.parse_args()

    on_chunk_saved = None
    if args.r2_remote:
        from r2_sync import upload_object

        def _sync_cb(written: int, out_path: Path) -> None:
            if written > 0:
                upload_object(args.r2_bucket, out_path, args.r2_remote, min_lines=1)

        on_chunk_saved = _sync_cb

    gen_fn = _make_vllm_generator(args.model, args.tp, args.max_model_len)
    summary = run_kaggle_batch_distill(
        pool_path=args.pool,
        out_path=args.out,
        generate_fn=gen_fn,
        model_id=args.model,
        batch_size=args.batch_size,
        chunk_size=args.chunk_size,
        max_lines=args.max_lines if args.max_lines > 0 else None,
        on_chunk_saved=on_chunk_saved,
    )
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
