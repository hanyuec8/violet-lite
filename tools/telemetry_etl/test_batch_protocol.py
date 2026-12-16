from pathlib import Path

from batch_protocol import (
    build_batch_messages,
    is_valid_translation,
    load_completed_hashes,
    parse_batch_response,
)


def test_load_completed_hashes_tolerates_truncated_eof(tmp_path: Path):
    p = tmp_path / "teacher.jsonl"
    p.write_text('{"id":"abc","src":"行くぞ","tgt":"가자"}\n{"id":"broken', encoding="utf-8")
    assert load_completed_hashes(p) == {"abc"}


def test_parse_batch_response_aligns_by_id_and_requeues_missing():
    items = [
        {"id": "h1", "src": "おはようございます", "source": "r2"},
        {"id": "h2", "src": "ちょっと待って", "source": "public"},
        {"id": "h3", "src": "ありがとう", "source": "public"},
    ]
    raw = '```json\n[{"id": 2, "ko": "고마워"}, {"id": 0, "ko": "좋은 아침이에요"}, {"id": 99, "ko": "extra"}]\n```'
    matched, unmatched = parse_batch_response(raw, items)
    assert [m["id"] for m in matched] == ["h3", "h1"]
    assert matched[0]["tgt"] == "고마워"
    assert matched[1]["tgt"] == "좋은 아침이에요"
    assert [u["id"] for u in unmatched] == ["h2"]


def test_is_valid_translation_rejects_empty_echo_kana_and_runaway():
    assert is_valid_translation("ちょっと待って", "잠깐만 기다려") is True
    assert is_valid_translation("ちょっと待って", "") is False
    assert is_valid_translation("ちょっと待って", "ちょっと待って") is False
    assert is_valid_translation("ちょっと待って", "ちょっと待ってよ") is False
    assert is_valid_translation("はい", "네" * 40) is False
    assert is_valid_translation("うわっ", "가나가나가나가나가나") is False


def test_build_batch_messages_formats_indexed_json():
    msgs = build_batch_messages([{"id": "h1", "src": "行くぞ"}])
    assert len(msgs) == 2
    assert msgs[0]["role"] == "system"
    assert '"id": 0' in msgs[1]["content"]
    assert "行くぞ" in msgs[1]["content"]
