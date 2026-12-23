from eval_translations import evaluate_predictions


def test_evaluate_predictions_computes_rates():
    rows = [
        {"src": "ちょっと待って", "pred": "잠깐만 기다려"},
        {"src": "おはようございます", "pred": "おはようございます"},
    ]
    metrics = evaluate_predictions(rows)
    assert metrics["count"] == 2
    assert metrics["valid_rate"] == 0.5
    assert metrics["kana_leak_rate"] == 0.5
    assert metrics["avg_len_ratio"] > 0.0
