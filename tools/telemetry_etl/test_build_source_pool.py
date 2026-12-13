import json
from pathlib import Path

from build_source_pool import (
    build_and_shard_pool,
    compute_src_hash,
    is_manga_candidate,
    write_sharded_pools,
)


def test_is_manga_candidate_filters_length_and_script():
    assert is_manga_candidate("そ、そうか…") is True
    assert is_manga_candidate("a") is False
    assert is_manga_candidate("Hello world only English") is False
    assert is_manga_candidate("あ" * 60, max_len=45) is False
    assert is_manga_candidate("123456") is False


def test_build_and_shard_pool_deduplicates_caps_and_disjoint_shards():
    rows = [
        {"src": "おはようございます", "source": "r2"},
        {"src": "おはようございます  ", "source": "public"},  # duplicate after normalize
        {"src": "ちょっと待ってよ！", "source": "ocr"},
        {"src": "そんなバカな…", "source": "public"},
        {"src": "行くぞ！", "source": "public"},
    ]
    res = build_and_shard_pool(rows, max_lines=3, groq_ratio=0.5)
    groq_ids = {r["id"] for r in res["groq"]}
    kaggle_ids = {r["id"] for r in res["kaggle"]}
    assert groq_ids.isdisjoint(kaggle_ids)
    assert len(groq_ids | kaggle_ids) == 3
    kept_sources = {r["source"] for r in res["groq"] + res["kaggle"]}
    assert "r2" in kept_sources and "ocr" in kept_sources
    assert compute_src_hash("おはようございます") in (groq_ids | kaggle_ids)
    assert res["stats"]["dropped_dup"] == 1


def test_write_sharded_pools_writes_files_and_summary(tmp_path: Path):
    rows = [
        {"src": "おはようございます", "source": "r2"},
        {"src": "ちょっと待ってよ！", "source": "ocr"},
        {"src": "そんなバカな…", "source": "public"},
    ]
    summary = write_sharded_pools(rows, tmp_path, max_lines=10, groq_ratio=0.5)
    assert (tmp_path / "groq_pool.jsonl").exists()
    assert (tmp_path / "kaggle_pool.jsonl").exists()
    assert (tmp_path / "pool_summary.json").exists()
    groq_lines = (tmp_path / "groq_pool.jsonl").read_text(encoding="utf-8").splitlines()
    kaggle_lines = (tmp_path / "kaggle_pool.jsonl").read_text(encoding="utf-8").splitlines()
    assert len(groq_lines) + len(kaggle_lines) == 3
    assert summary["kept"] == 3
    parsed = json.loads((tmp_path / "pool_summary.json").read_text(encoding="utf-8"))
    assert parsed["kept"] == 3
