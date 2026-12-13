// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/translation_model_catalog.dart';

class ModelComparisonCard extends StatefulWidget {
  final DeviceTierClass deviceClass;
  final LlamaTier recommendedTier;
  final bool isDark;
  final Color accent;
  final Map<LlamaTier, LlamaBenchmarkResult> measuredResults;

  const ModelComparisonCard({
    super.key,
    required this.deviceClass,
    required this.recommendedTier,
    required this.isDark,
    required this.accent,
    this.measuredResults = const {},
  });

  @override
  State<ModelComparisonCard> createState() => _ModelComparisonCardState();
}

class _ModelComparisonCardState extends State<ModelComparisonCard> {
  bool _showSamples = false;

  Widget _buildMetricBar({
    required String label,
    required String valueText,
    required double ratio,
    required Color barColor,
    required bool isRecommended,
    String? measuredBadge,
  }) {
    final textColor = widget.isDark ? Colors.white : Colors.black87;
    final subColor = widget.isDark ? Colors.white70 : Colors.black54;
    final trackColor =
        widget.isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.08);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
            if (isRecommended) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: widget.accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  '추천',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    color: widget.accent,
                  ),
                ),
              ),
            ],
            const Spacer(),
            Text(
              valueText,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: subColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: ratio.clamp(0.05, 1.0),
            minHeight: 7,
            backgroundColor: trackColor,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
        if (measuredBadge != null) ...[
          const SizedBox(height: 3),
          Text(
            measuredBadge,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: Colors.tealAccent.shade400,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildDeltaPill({
    required IconData icon,
    required String text,
    required Color tint,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: widget.isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: tint),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: widget.isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t1 = TranslationModelCatalog.tier1Profile;
    final t2 = TranslationModelCatalog.tier2Profile;
    final delta = TranslationModelCatalog.compareForDevice(widget.deviceClass);

    final maxTok = math.max(delta.hymtOutputTokPerSec, delta.qwenOutputTokPerSec);
    final t1Measured = widget.measuredResults[LlamaTier.tier1];
    final t2Measured = widget.measuredResults[LlamaTier.tier2];

    final cardColor =
        widget.isDark ? const Color(0xFF22222A) : Colors.grey.shade100;
    final borderColor =
        widget.isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.08);
    final subColor = widget.isDark ? Colors.white60 : Colors.black54;

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '모델 속도 · 번역 품질 비교',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: widget.isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '기준 벤치마크 (${widget.deviceClass.label})',
                  style: TextStyle(fontSize: 10, color: subColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '평균 출력 토큰 속도',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: subColor,
            ),
          ),
          const SizedBox(height: 6),
          _buildMetricBar(
            label: 'HY-MT1.5 1.6B',
            valueText:
                '평균 ${delta.hymtOutputTokPerSec.toStringAsFixed(0)} tok/s · ~${t1.avgPageSec(widget.deviceClass).toStringAsFixed(1)}초/쪽',
            ratio: maxTok > 0 ? delta.hymtOutputTokPerSec / maxTok : 0.5,
            barColor: widget.accent,
            isRecommended: widget.recommendedTier == LlamaTier.tier1,
            measuredBadge: t1Measured?.tokensPerSec != null
                ? '내 기기 실측: ${t1Measured!.tokensPerSec!.toStringAsFixed(1)} tok/s (${t1Measured.activeBackend.toUpperCase()})'
                : null,
          ),
          const SizedBox(height: 8),
          _buildMetricBar(
            label: 'Qwen3 0.47B',
            valueText:
                '평균 ${delta.qwenOutputTokPerSec.toStringAsFixed(0)} tok/s · ~${t2.avgPageSec(widget.deviceClass).toStringAsFixed(1)}초/쪽',
            ratio: maxTok > 0 ? delta.qwenOutputTokPerSec / maxTok : 1.0,
            barColor: Colors.teal,
            isRecommended: widget.recommendedTier == LlamaTier.tier2,
            measuredBadge: t2Measured?.tokensPerSec != null
                ? '내 기기 실측: ${t2Measured!.tokensPerSec!.toStringAsFixed(1)} tok/s (${t2Measured.activeBackend.toUpperCase()})'
                : null,
          ),
          const SizedBox(height: 8),
          _buildDeltaPill(
            icon: Icons.speed_rounded,
            text: '출력 토큰 차이: ${delta.speedSummary}',
            tint: Colors.teal,
          ),
          const SizedBox(height: 12),
          Text(
            '번역 품질 (만화 홀드아웃 391문장 기준)',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: subColor,
            ),
          ),
          const SizedBox(height: 6),
          _buildMetricBar(
            label: 'HY-MT1.5 1.6B (일·영·중)',
            valueText: 'chrF++ ${t1.chrfPp.toStringAsFixed(2)}',
            ratio: t1.chrfPp / 42.0,
            barColor: widget.accent,
            isRecommended: false,
          ),
          const SizedBox(height: 8),
          _buildMetricBar(
            label: 'Qwen3 0.47B (일본어 전용)',
            valueText: 'chrF++ ${t2.chrfPp.toStringAsFixed(2)}',
            ratio: t2.chrfPp / 42.0,
            barColor: Colors.blueGrey,
            isRecommended: false,
          ),
          const SizedBox(height: 8),
          _buildDeltaPill(
            icon: Icons.auto_awesome_rounded,
            text: '번역 성능 차이: ${delta.qualitySummary}',
            tint: widget.accent,
          ),
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _showSamples = !_showSamples),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    _showSamples ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: widget.accent,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _showSamples ? '실제 만화 대사 번역 예시 접기' : '실제 만화 대사 번역 예시 비교 보기',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: widget.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_showSamples) ...[
            const SizedBox(height: 6),
            for (final sample in TranslationModelCatalog.sampleComparisons)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: widget.isDark
                      ? Colors.black.withValues(alpha: 0.25)
                      : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '원문: ${sample.sourceJa}',
                      style: TextStyle(fontSize: 11, color: subColor),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'HY-MT1.5: ${sample.hymtKo}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Qwen3: ${sample.qwenKo}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: widget.isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sample.highlightNote,
                      style: TextStyle(fontSize: 10.5, color: subColor),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
