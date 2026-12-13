import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "kaggle"))

from kaggle_teacher_vllm import (
    build_vllm_engine_kwargs,
    run_kaggle_batch_distill,
)


def test_vllm_kwargs_enforce_t4_half_and_tp2():
    kw = build_vllm_engine_kwargs("Qwen/Qwen3-30B-A3B-GPTQ-Int4")
    assert kw["tensor_parallel_size"] == 2
    assert kw["dtype"] == "half"
    assert kw["max_model_len"] == 2048
    assert kw["enforce_eager"] is True


def test_kaggle_batch_distill_checkpoints_resumes_and_supports_max_lines(tmp_path: Path):
    pool = tmp_path / "kaggle_pool.jsonl"
    out = tmp_path / "teacher_kaggle.jsonl"
    pool.write_text(
        "\n".join(
            json.dumps({"id": f"k{i}", "src": f"テスト{i}", "source": "public"}, ensure_ascii=False)
            for i in range(4)
        )
        + "\n",
        encoding="utf-8",
    )

    def fake_gen(prompts):
        if len(prompts) == 1:
            return ['[{"id": 0, "ko": "테스트0"}, {"id": 1, "ko": "테스트1"}]']
        return [
            '[{"id": 0, "ko": "테스트2"}, {"id": 1, "ko": "테스트3"}]',
        ]

    # Smoke test with max_lines=2
    s1 = run_kaggle_batch_distill(pool, out, fake_gen, batch_size=2, chunk_size=2, max_lines=2)
    assert s1["written"] == 2 and s1["skipped"] == 0

    # Full resume finishes remaining 2
    s2 = run_kaggle_batch_distill(
        pool,
        out,
        lambda prompts: ['[{"id": 0, "ko": "테스트2"}, {"id": 1, "ko": "테스트3"}]'],
        batch_size=2,
        chunk_size=2,
    )
    assert s2["written"] == 2 and s2["skipped"] == 2

    # Third run skips all 4
    s3 = run_kaggle_batch_distill(pool, out, lambda prompts: [], batch_size=2, chunk_size=2)
    assert s3["written"] == 0 and s3["skipped"] == 4
