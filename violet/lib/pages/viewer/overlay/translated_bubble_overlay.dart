// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';

/// 뷰어 이미지 위에 번역된 말풍선 오버레이를 렌더링합니다.
/// 항상 `IgnorePointer(ignoring: true)`로 감싸 핀치줌·더블탭·페이지 넘김 제스처를 방해하지 않습니다.
class TranslatedBubbleOverlay extends StatelessWidget {
  final LabPageReport? report;
  final bool showOriginal;
  final BoxFit fit;

  const TranslatedBubbleOverlay({
    super.key,
    required this.report,
    this.showOriginal = false,
    this.fit = BoxFit.contain,
  });

  @override
  Widget build(BuildContext context) {
    final data = report;
    if (data == null || data.bubbles.isEmpty || data.imageWidth <= 0 || data.imageHeight <= 0) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      ignoring: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.hasBoundedWidth ||
              !constraints.hasBoundedHeight ||
              constraints.maxWidth <= 0 ||
              constraints.maxHeight <= 0) {
            return const SizedBox.shrink();
          }

          final fitted = applyBoxFit(
            fit,
            Size(data.imageWidth.toDouble(), data.imageHeight.toDouble()),
            Size(constraints.maxWidth, constraints.maxHeight),
          );
          final renderW = fitted.destination.width;
          final renderH = fitted.destination.height;
          final offsetX = (constraints.maxWidth - renderW) / 2.0;
          final offsetY = (constraints.maxHeight - renderH) / 2.0;

          return Stack(
            clipBehavior: Clip.none,
            children: [
              for (final bubble in data.bubbles)
                ..._buildBubbleWidgets(
                  bubble: bubble,
                  renderW: renderW,
                  renderH: renderH,
                  offsetX: offsetX,
                  offsetY: offsetY,
                  showOriginal: showOriginal,
                ),
            ],
          );
        },
      ),
    );
  }
}

List<Widget> _buildBubbleWidgets({
  required LabBubbleResult bubble,
  required double renderW,
  required double renderH,
  required double offsetX,
  required double offsetY,
  required bool showOriginal,
}) {
  final rawLeft = offsetX + bubble.normalizedRect.left * renderW;
  final rawTop = offsetY + bubble.normalizedRect.top * renderH;
  final rawW = bubble.normalizedRect.width * renderW;
  final rawH = bubble.normalizedRect.height * renderH;

  final padX = math.min(5.0, rawW * 0.12);
  final padY = math.min(4.0, rawH * 0.08);
  final minLeft = offsetX;
  final maxRight = offsetX + renderW;
  final minTop = offsetY;
  final maxBottom = offsetY + renderH;

  final left = (rawLeft - padX).clamp(minLeft, math.max(minLeft, maxRight - 24.0));
  final top = (rawTop - padY).clamp(minTop, math.max(minTop, maxBottom - 16.0));
  final right = (rawLeft + rawW + padX).clamp(math.min(maxRight, left + 24.0), maxRight);
  final bottom = (rawTop + rawH + padY).clamp(math.min(maxBottom, top + 16.0), maxBottom);
  final boxW = math.max(16.0, right - left);
  final boxH = math.max(12.0, bottom - top);

  final text = showOriginal ? bubble.originalText : bubble.translatedText;
  final innerW = math.max(12.0, boxW - 6.0);
  final innerH = math.max(10.0, boxH - 6.0);
  final layout = _fitBubbleLayout(text, innerW, innerH);

  final style = bubble.visualStyle;
  final isFloatingCg = style == BubbleVisualStyle.floatingCg;
  final isDarkBubble = style == BubbleVisualStyle.darkBubble;
  final useLightBgText = isFloatingCg && bubble.avgBgLuma >= 165;
  final textColor = useLightBgText
      ? Colors.black
      : ((isFloatingCg || isDarkBubble) ? Colors.white : Colors.black);

  final textChild = FittedBox(
    fit: BoxFit.scaleDown,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: innerW),
      child: Text(
        layout.text,
        textAlign: TextAlign.center,
        softWrap: true,
        style: TextStyle(
          color: textColor,
          fontSize: layout.fontSize,
          fontWeight: isFloatingCg ? FontWeight.w700 : FontWeight.w600,
          height: 1.12,
          shadows: isFloatingCg
              ? const [
                  Shadow(color: Colors.black, blurRadius: 3.0, offset: Offset(0, 1)),
                  Shadow(color: Colors.black87, blurRadius: 1.5),
                ]
              : null,
        ),
      ),
    ),
  );

  if (isFloatingCg) {
    final bgRects = bubble.lineRects.isNotEmpty
        ? bubble.lineRects
        : [bubble.normalizedRect];
    final adaptiveTint = bubble.bgTintColor;
    return [
      for (final lr in bgRects)
        Positioned(
          left: (offsetX + lr.left * renderW)
              .clamp(minLeft, math.max(minLeft, maxRight - 4.0))
              .toDouble(),
          top: (offsetY + lr.top * renderH)
              .clamp(minTop, math.max(minTop, maxBottom - 4.0))
              .toDouble(),
          width: (lr.width * renderW).clamp(4.0, renderW).toDouble(),
          height: (lr.height * renderH).clamp(4.0, renderH).toDouble(),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: Container(color: adaptiveTint),
            ),
          ),
        ),
      Positioned(
        left: left.toDouble(),
        top: top.toDouble(),
        width: boxW.toDouble(),
        height: boxH.toDouble(),
        child: Container(
          padding: const EdgeInsets.all(3),
          alignment: Alignment.center,
          child: textChild,
        ),
      ),
    ];
  }

  return [
    Positioned(
      left: left.toDouble(),
      top: top.toDouble(),
      width: boxW.toDouble(),
      height: boxH.toDouble(),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: isDarkBubble
              ? Colors.black.withValues(alpha: 0.90)
              : Colors.white.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(math.min(12.0, math.min(boxW, boxH) * 0.25)),
        ),
        alignment: Alignment.center,
        child: textChild,
      ),
    ),
  ];
}

({double fontSize, String text}) _fitBubbleLayout(
  String rawText,
  double boxW,
  double boxH,
) {
  final text = rawText.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return (fontSize: 10.0, text: '');
  final len = text.length;
  final area = boxW * boxH;
  final est = math.sqrt(area / math.max(1, len * 1.15));
  final fontSize = est.clamp(9.0, 20.0);
  return (fontSize: fontSize, text: text);
}
