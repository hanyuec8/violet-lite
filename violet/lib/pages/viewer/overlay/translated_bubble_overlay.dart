// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
import 'package:violet/pages/viewer/overlay/korean_bubble_line_breaker.dart';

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

enum CgHorizontalAnchor { left, center, right }

CgHorizontalAnchor resolveCgHorizontalAnchor(Rect normalizedRect) {
  final cx = normalizedRect.center.dx;
  if (cx <= 0.38) return CgHorizontalAnchor.left;
  if (cx >= 0.62) return CgHorizontalAnchor.right;
  return CgHorizontalAnchor.center;
}

Rect computeExpandedBubbleRect({
  required Rect normalizedRect,
  required String text,
  required bool isFloatingCg,
  required double renderW,
  required double renderH,
  required double offsetX,
  required double offsetY,
}) {
  final rawLeft = offsetX + normalizedRect.left * renderW;
  final rawTop = offsetY + normalizedRect.top * renderH;
  final rawW = normalizedRect.width * renderW;
  final rawH = normalizedRect.height * renderH;

  final minLeft = offsetX;
  final maxRight = offsetX + renderW;
  final minTop = offsetY;
  final maxBottom = offsetY + renderH;

  final textLen = KoreanBubbleLineBreaker.normalizeSpaces(text).length;

  late final double targetW;
  late final double targetH;
  late final double edgeMarginX;
  late final double edgeMarginY;

  if (isFloatingCg) {
    // CG 세로쓰기는 화면 양옆 가장자리에 붙어 있는 경우가 많으므로
    // 원문 위치에 앵커를 고정한 채 과도하게 중앙으로 침범하지 않는 폭(최대 46%)으로만 확장합니다.
    final desiredCgW = textLen <= 8
        ? 104.0
        : (textLen <= 20 ? 148.0 : (textLen <= 40 ? 182.0 : 205.0));
    final maxCgW = math.max(28.0, math.min(renderW - 12.0, renderW * 0.46));
    final minExpandW = math.min(maxCgW, math.max(rawW + 12.0, desiredCgW));
    targetW = minExpandW.clamp(24.0, math.max(24.0, renderW - 12.0));

    final maxAvailH = math.max(20.0, renderH - 12.0);
    targetH = math.max(rawH + 8.0, 38.0).clamp(20.0, maxAvailH);
    edgeMarginX = math.min(6.0, renderW * 0.02);
    edgeMarginY = math.min(6.0, renderH * 0.02);
  } else {
    // 일반 말풍선은 기본 여백(최대 7px)을 두되, 세로 1줄 말풍선처럼 폭이 매우 좁아
    // 한국어 단일 어절(예: 거기까지는…)이 잘릴 위험이 있을 때만 어절 폭만큼 완만하게 확장합니다.
    final basePadX = math.min(7.0, math.max(3.0, rawW * 0.10));
    final baseW = rawW + basePadX * 2.0;
    final minWordNeedW = _measureLongestWordBoxWidth(text, fontSize: 9.0, isFloatingCg: false);
    final capExpandW = math.max(baseW, math.min(rawW + 30.0, math.max(baseW, minWordNeedW)));

    final padY = math.min(5.0, math.max(2.0, rawH * 0.08));
    final maxAvailW = math.max(24.0, renderW - 8.0);
    final maxAvailH = math.max(20.0, renderH - 8.0);

    targetW = capExpandW.clamp(24.0, maxAvailW);
    targetH = (rawH + padY * 2.0).clamp(20.0, maxAvailH);
    edgeMarginX = math.min(4.0, renderW * 0.01);
    edgeMarginY = math.min(4.0, renderH * 0.01);
  }

  final centerX = rawLeft + rawW / 2.0;
  final centerY = rawTop + rawH / 2.0;

  final boundMinX = minLeft + edgeMarginX;
  final boundMaxX = math.max(boundMinX, maxRight - edgeMarginX - targetW);
  final boundMinY = minTop + edgeMarginY;
  final boundMaxY = math.max(boundMinY, maxBottom - edgeMarginY - targetH);

  late final double desiredLeft;
  if (isFloatingCg) {
    switch (resolveCgHorizontalAnchor(normalizedRect)) {
      case CgHorizontalAnchor.left:
        // 왼쪽 가장자리 원문 시작점에 왼쪽 앵커 고정 (오른쪽으로만 확장)
        desiredLeft = rawLeft - 2.0;
        break;
      case CgHorizontalAnchor.right:
        // 오른쪽 가장자리 원문 끝점에 오른쪽 앵커 고정 (왼쪽으로만 확장)
        desiredLeft = (rawLeft + rawW + 2.0) - targetW;
        break;
      case CgHorizontalAnchor.center:
        desiredLeft = centerX - targetW / 2.0;
        break;
    }
  } else {
    desiredLeft = centerX - targetW / 2.0;
  }

  final left = desiredLeft.clamp(boundMinX, boundMaxX);
  final top = (centerY - targetH / 2.0).clamp(boundMinY, boundMaxY);

  return Rect.fromLTWH(left.toDouble(), top.toDouble(), targetW, targetH);
}

List<Widget> _buildBubbleWidgets({
  required LabBubbleResult bubble,
  required double renderW,
  required double renderH,
  required double offsetX,
  required double offsetY,
  required bool showOriginal,
}) {
  final style = bubble.visualStyle;
  final isFloatingCg = style == BubbleVisualStyle.floatingCg;
  final isDarkBubble = style == BubbleVisualStyle.darkBubble;
  final text = showOriginal ? bubble.originalText : bubble.translatedText;

  final box = computeExpandedBubbleRect(
    normalizedRect: bubble.normalizedRect,
    text: text,
    isFloatingCg: isFloatingCg,
    renderW: renderW,
    renderH: renderH,
    offsetX: offsetX,
    offsetY: offsetY,
  );
  final left = box.left;
  final top = box.top;
  final boxW = box.width;
  final boxH = box.height;

  final minLeft = offsetX;
  final maxRight = offsetX + renderW;
  final minTop = offsetY;
  final maxBottom = offsetY + renderH;

  final rawW = bubble.normalizedRect.width * renderW;
  final rawH = bubble.normalizedRect.height * renderH;
  final innerW = math.max(12.0, boxW - 6.0);
  final innerH = math.max(10.0, boxH - 4.0);
  final layout = _fitBubbleLayout(
    text,
    innerW,
    innerH,
    rawW: rawW,
    rawH: rawH,
    originalText: bubble.originalText,
    isFloatingCg: isFloatingCg,
    isKorean: !showOriginal,
  );

  final cgAnchor = isFloatingCg
      ? resolveCgHorizontalAnchor(bubble.normalizedRect)
      : CgHorizontalAnchor.center;
  final containerAlignment = switch (cgAnchor) {
    CgHorizontalAnchor.left => Alignment.centerLeft,
    CgHorizontalAnchor.right => Alignment.centerRight,
    CgHorizontalAnchor.center => Alignment.center,
  };
  final textAlign = switch (cgAnchor) {
    CgHorizontalAnchor.left => TextAlign.left,
    CgHorizontalAnchor.right => TextAlign.right,
    CgHorizontalAnchor.center => TextAlign.center,
  };

  final useLightBgText = isFloatingCg && bubble.avgBgLuma >= 165;
  final textColor = useLightBgText
      ? Colors.black
      : ((isFloatingCg || isDarkBubble) ? Colors.white : Colors.black);

  final textChild = FittedBox(
    fit: BoxFit.scaleDown,
    alignment: containerAlignment,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: layout.layoutWidth),
      child: Text(
        layout.text,
        textAlign: textAlign,
        softWrap: true,
        style: TextStyle(
          color: textColor,
          fontSize: layout.fontSize,
          fontWeight: isFloatingCg ? FontWeight.w700 : FontWeight.w600,
          height: 1.15,
          shadows: isFloatingCg
              ? (useLightBgText
                  ? const [
                      Shadow(color: Colors.white, blurRadius: 3.5),
                      Shadow(color: Colors.white, blurRadius: 1.5, offset: Offset(0.5, 0.5)),
                      Shadow(color: Colors.white, blurRadius: 1.5, offset: Offset(-0.5, -0.5)),
                    ]
                  : const [
                      Shadow(color: Colors.black, blurRadius: 4.0, offset: Offset(0, 1)),
                      Shadow(color: Colors.black, blurRadius: 2.0, offset: Offset(0.6, 0.6)),
                      Shadow(color: Colors.black, blurRadius: 2.0, offset: Offset(-0.6, -0.6)),
                    ])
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
        left: left,
        top: top,
        width: boxW,
        height: boxH,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          alignment: containerAlignment,
          child: textChild,
        ),
      ),
    ];
  }

  return [
    Positioned(
      left: left,
      top: top,
      width: boxW,
      height: boxH,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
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

double _measureLongestWordBoxWidth(
  String rawText, {
  required double fontSize,
  required bool isFloatingCg,
}) {
  final words = KoreanBubbleLineBreaker.normalizeSpaces(rawText)
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return 0.0;
  final tp = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
  final style = TextStyle(
    fontSize: fontSize,
    fontWeight: isFloatingCg ? FontWeight.w700 : FontWeight.w600,
    height: 1.15,
  );
  var maxW = 0.0;
  for (final w in words) {
    if (w.runes.length > 8) continue;
    tp.text = TextSpan(text: w, style: style);
    tp.layout();
    if (tp.width > maxW) maxW = tp.width;
  }
  return maxW > 0.0 ? maxW + 10.0 : 0.0;
}

({double fontSize, String text, double layoutWidth}) _fitBubbleLayout(
  String rawText,
  double boxW,
  double boxH, {
  required double rawW,
  required double rawH,
  required String originalText,
  required bool isFloatingCg,
  required bool isKorean,
}) {
  final text = KoreanBubbleLineBreaker.normalizeSpaces(rawText);
  if (text.isEmpty) return (fontSize: 10.0, text: '', layoutWidth: boxW);

  // 원문 말풍선 면적과 원문 글자 수로부터 원래 만화 식자 크기를 추정해
  // 번역 폰트가 원문보다 과도하게 커지지 않도록 상한을 제한합니다.
  final origLen = math.max(2, originalText.trim().replaceAll(RegExp(r'\s+'), '').length);
  final rawArea = math.max(400.0, rawW * rawH);
  final origFontEst = 0.56 * math.sqrt(rawArea / origLen);
  final maxFont = isFloatingCg
      ? origFontEst.clamp(11.0, 14.5)
      : origFontEst.clamp(10.5, 15.0);
  final minFont = isFloatingCg ? 9.5 : 8.5;
  final fontWeight = isFloatingCg ? FontWeight.w700 : FontWeight.w600;

  final singleTp = TextPainter(
    textDirection: TextDirection.ltr,
    maxLines: 1,
  );
  final blockTp = TextPainter(
    textDirection: TextDirection.ltr,
    textAlign: TextAlign.center,
  );

  double measureWord(String word, TextStyle style) {
    singleTp.text = TextSpan(text: word, style: style);
    singleTp.layout();
    return singleTp.width;
  }

  ({bool fits, String formatted, double layoutW}) evaluate(double fontSize) {
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      height: 1.15,
    );
    final formatted = isKorean
        ? KoreanBubbleLineBreaker.breakLines(
            text,
            maxWidth: boxW,
            measureWidth: (s) => measureWord(s, style),
          )
        : text;
    var neededLineW = boxW;
    if (isKorean) {
      for (final line in formatted.split('\n')) {
        final lw = measureWord(line, style);
        if (lw > neededLineW && lw <= boxW * 1.38) {
          neededLineW = lw + 1.0;
        }
      }
    }
    blockTp.text = TextSpan(text: formatted, style: style);
    blockTp.layout(maxWidth: neededLineW);
    final fits = blockTp.width <= boxW + 0.5 && blockTp.height <= boxH + 0.5;
    return (fits: fits, formatted: formatted, layoutW: neededLineW);
  }

  // 최대 폰트가 그대로 들어가면 즉시 반환
  final topEval = evaluate(maxFont);
  if (topEval.fits) {
    return (fontSize: maxFont, text: topEval.formatted, layoutWidth: topEval.layoutW);
  }

  // 이진 탐색으로 박스에 맞는 최대 가독 폰트 크기 탐색 (6회 이내)
  var lo = minFont;
  var hi = maxFont;
  final minEval = evaluate(minFont);
  var bestFont = minFont;
  var bestText = minEval.formatted;
  var bestLayoutW = minEval.layoutW;

  for (var iter = 0; iter < 6; iter++) {
    final mid = (lo + hi) / 2.0;
    final res = evaluate(mid);
    if (res.fits) {
      bestFont = mid;
      bestText = res.formatted;
      bestLayoutW = res.layoutW;
      lo = mid;
    } else {
      hi = mid;
    }
  }

  return (fontSize: bestFont, text: bestText, layoutWidth: bestLayoutW);
}
