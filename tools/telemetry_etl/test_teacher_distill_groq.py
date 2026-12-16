import json
from pathlib import Path

import pytest

from teacher_distill_groq import distill_pool_groq, load_groq_config


class RateLimitError(Exception):
    status_code = 429


class FakeClient:
    def __init__(self, responses):
        self._responses = list(responses)
        self.calls = 0

    def chat_json(self, messages, model):
        self.calls += 1
        item = self._responses.pop(0)
        if isinstance(item, Exception):
            raise item
        return item


def test_distill_resumes_and_stops_cleanly_on_429(tmp_path: Path):
    pool = tmp_path / "pool.jsonl"
    out = tmp_path / "out.jsonl"
    pool.write_text(
        "\n".join(
            [
                json.dumps({"id": "h1", "src": "行くぞ", "source": "r2"}, ensure_ascii=False),
                json.dumps({"id": "h2", "src": "待って", "source": "public"}, ensure_ascii=False),
                json.dumps({"id": "h3", "src": "ありがとう", "source": "public"}, ensure_ascii=False),
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    out.write_text(
        json.dumps({"id": "h1", "src": "行くぞ", "tgt": "가자", "source": "r2"}, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )

    client = FakeClient(
        [
            '[{"id": 0, "ko": "기다려"}]',
            RateLimitError("TPD reached"),
        ]
    )
    summary = distill_pool_groq(
        pool,
        out,
        client,
        model="qwen/qwen3.8-27b",
        batch_size=1,
        delay_sec=0.0,
    )
    assert summary["skipped"] == 1
    assert summary["written"] == 1
    assert summary["stopped_on_rate_limit"] is True
    assert len(out.read_text(encoding="utf-8").splitlines()) == 2


def test_distill_respects_max_batches_for_smoke_test(tmp_path: Path):
    pool = tmp_path / "pool.jsonl"
    out = tmp_path / "out.jsonl"
    pool.write_text(
        "\n".join(
            [
                json.dumps({"id": "h1", "src": "行くぞ", "source": "r2"}, ensure_ascii=False),
                json.dumps({"id": "h2", "src": "待って", "source": "public"}, ensure_ascii=False),
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    client = FakeClient(['[{"id": 0, "ko": "가자"}]', '[{"id": 0, "ko": "기다려"}]'])
    s1 = distill_pool_groq(pool, out, client, batch_size=1, delay_sec=0.0, max_batches=1)
    assert s1["written"] == 1 and s1["batches_run"] == 1 and s1["skipped"] == 0
    s2 = distill_pool_groq(pool, out, client, batch_size=1, delay_sec=0.0, max_batches=1)
    assert s2["written"] == 1 and s2["batches_run"] == 1 and s2["skipped"] == 1


def test_load_groq_config_fails_without_key_and_does_not_leak(monkeypatch, tmp_path: Path):
    monkeypatch.delenv("GROQ_API_KEY", raising=False)
    empty_env = tmp_path / ".env"
    empty_env.write_text("", encoding="utf-8")
    with pytest.raises(RuntimeError, match="GROQ_API_KEY"):
        load_groq_config(empty_env)
