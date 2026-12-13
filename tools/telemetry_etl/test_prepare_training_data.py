from prepare_training_data import build_sft_and_dpo_datasets


def test_build_sft_and_dpo_zero_leakage_and_ocr_upsample():
    rows = [
        {"id": "ffffffff", "src": "おはようございます", "tgt": "좋은 아침이에요", "source": "r2"},
        {"id": "eeeeee00", "src": "ちょっと待って", "tgt": "잠깐만 기다려", "source": "public"},
        {"id": "dddddd00", "src": "行くぞ", "tgt": "行くぞ", "source": "public"},  # invalid echo
    ]
    res = build_sft_and_dpo_datasets(
        rows,
        rejected_by_id={"ffffffff": "오하요고자이마스"},
        eval_ratio=0.0,
        ocr_upsample=3,
        noise_ratio=0.0,
    )
    assert res["stats"]["dropped_invalid"] == 1
    assert len(res["sft_train"]) == 4  # 3x r2 + 1x public
    assert len(res["dpo_train"]) == 1
    assert res["dpo_train"][0]["chosen"] == "좋은 아침이에요"
    assert res["dpo_train"][0]["rejected"] == "오하요고자이마스"


def test_build_sft_eval_never_leaks_train_ids():
    rows = [
        {"id": f"{i:08x}", "src": f"テスト文{i}", "tgt": f"테스트 문장 {i}", "source": "ocr"}
        for i in range(100)
    ]
    res = build_sft_and_dpo_datasets(rows, eval_ratio=0.2, ocr_upsample=3, noise_ratio=0.5)
    train_ids = {r["id"] for r in res["sft_train"]}
    eval_ids = {r["id"] for r in res["sft_eval"]}
    assert train_ids.isdisjoint(eval_ids)
    assert len(eval_ids) > 0 and len(train_ids) > 0
