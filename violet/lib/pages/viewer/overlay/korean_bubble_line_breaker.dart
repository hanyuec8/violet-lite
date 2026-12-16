// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:math' as math;

typedef TextWidthMeasure = double Function(String text);

/// 한국어 문법·구문 경계를 고려해 말풍선/CG 텍스트를 최적의 줄로 나눕니다.
/// - 어절(공백) 단위를 보존해 단어 중간 절단을 방지합니다.
/// - 문장부호(`. ! ? , … ~`) 뒤 줄바꿈을 우대하고, 의존명사·짧은 종결부가
///   혼자 떨어지는 고아 줄(orphan)을 억제합니다.
class KoreanBubbleLineBreaker {
  static const Set<String> _dependentWords = {
    '수',
    '것',
    '거',
    '게',
    '데',
    '줄',
    '뿐',
    '때',
    '듯',
    '중',
    '지',
    '채',
    '바',
    '안',
    '못',
    '더',
    '잘',
    '좀',
    '다',
  };

  static const Set<String> _shortPredicateEndings = {
    '있어',
    '없어',
    '않아',
    '같아',
    '줘요',
    '해요',
    '돼요',
    '줄게',
    '봐요',
    '거야',
    '건가',
    '잖아',
    '네요',
    '군요',
    '세요',
    '어요',
    '아요',
    '야',
    '요',
  };

  static final RegExp _strongPunctuationEnd = RegExp(r'[.!?…~♥♡♪]+$');
  static final RegExp _softPunctuationEnd = RegExp(r'[,·:;]+$');
  static final RegExp _trailingPunctStrip = RegExp(r'''[.!?,…~♥♡♪·:;"')\]}]+$''');
  static final RegExp _leadingPunctStrip = RegExp(r'''^["'(\[{]+''');

  static String normalizeSpaces(String rawText) =>
      rawText.trim().replaceAll(RegExp(r'\s+'), ' ');

  static String _stripPunct(String word) {
    return word
        .replaceAll(_leadingPunctStrip, '')
        .replaceAll(_trailingPunctStrip, '');
  }

  /// [rawText]를 [maxWidth] 이내에서 한국어 문법·균형 기준으로 줄바꿈합니다.
  static String breakLines(
    String rawText, {
    required double maxWidth,
    required TextWidthMeasure measureWidth,
  }) {
    final text = normalizeSpaces(rawText);
    if (text.isEmpty || maxWidth <= 0) return text;

    // 1줄로 그대로 들어가면 줄바꿈 불필요
    final totalWidth = measureWidth(text);
    if (totalWidth <= maxWidth) return text;

    final rawWords = text.split(' ').where((w) => w.isNotEmpty).toList();
    if (rawWords.isEmpty) return text;

    // 단일 어절은 가급적 온전히 보존하고, 극단적 장문 어절(8자 이상 또는 폭 1.35배 초과)만 음절 분할
    final spaceWidth = math.max(2.0, measureWidth(' ') * 0.95);
    final words = <String>[];
    for (final w in rawWords) {
      final wWidth = measureWidth(w);
      final runeCount = w.runes.length;
      final allowNoSplit = runeCount <= 7 && wWidth <= maxWidth * 1.35;
      if (wWidth <= maxWidth || runeCount <= 2 || allowNoSplit) {
        words.add(w);
      } else {
        words.addAll(_splitOverlongWord(w, maxWidth, measureWidth));
      }
    }

    final n = words.length;
    if (n <= 1) return words.join();

    final wordWidths = List<double>.generate(n, (i) => measureWidth(words[i]));

    // 균형 잡힌 목표 줄 너비 계산
    final estLines = (totalWidth / (maxWidth * 0.86)).ceil().clamp(2, n);
    final idealWidth = (totalWidth / estLines).clamp(maxWidth * 0.42, maxWidth);

    final dp = List<double>.filled(n + 1, double.infinity);
    final nextBreak = List<int>.filled(n, n);
    dp[n] = 0.0;

    for (var i = n - 1; i >= 0; i--) {
      var lineWidth = 0.0;
      for (var j = i; j < n; j++) {
        lineWidth += (j == i ? 0.0 : spaceWidth) + wordWidths[j];
        if (j > i && lineWidth > maxWidth) {
          break;
        }

        final isLastLine = j == n - 1;
        var cost = 8.0; // 줄 수 억제 기본 비용

        if (lineWidth > maxWidth) {
          final over = (lineWidth - maxWidth) / maxWidth;
          cost += 400.0 + over * over * 600.0;
        } else if (!isLastLine) {
          final diff = (idealWidth - lineWidth) / maxWidth;
          cost += diff * diff * 85.0;
          // 너무 짧은 줄(목표 폭 40% 미만) 억제
          if (lineWidth < maxWidth * 0.36) {
            cost += 18.0;
          }
        } else {
          // 마지막 줄: 너무 짧은 고아 줄(특히 1어절 짧은 서술어/단음절) 억제
          final lastWordCount = j - i + 1;
          final lastCleanLen = _stripPunct(words[i]).length;
          if (lastWordCount == 1 && lastCleanLen <= 2 && i > 0) {
            cost += 55.0;
          } else if (lastWordCount == 1 && lastCleanLen <= 4 && i > 0) {
            cost += 22.0;
          } else if (lineWidth < idealWidth * 0.45) {
            final shortRatio = (idealWidth * 0.45 - lineWidth) / maxWidth;
            cost += shortRatio * 35.0;
          }
        }

        if (!isLastLine) {
          final endWord = words[j];
          final nextWord = words[j + 1];
          final nextClean = _stripPunct(nextWord);
          final endClean = _stripPunct(endWord);

          // 문장/구절 경계 뒤 줄바꿈 우대
          if (_strongPunctuationEnd.hasMatch(endWord)) {
            cost -= 24.0;
          } else if (_softPunctuationEnd.hasMatch(endWord)) {
            cost -= 15.0;
          }

          // 한 글자 어절 혼자 줄에 남기 방지 (문장부호로 끝난 감탄사 예외)
          if (i == j &&
              endClean.length <= 1 &&
              !_strongPunctuationEnd.hasMatch(endWord)) {
            cost += 28.0;
          }

          // 의존명사/짧은 수식어/보조용언 앞에서 끊지 않도록 페널티
          if (_dependentWords.contains(nextClean)) {
            cost += 34.0;
          } else if (_shortPredicateEndings.contains(nextClean) &&
              j + 1 == n - 1) {
            cost += 38.0;
          }

          // 앞말이 짧은 관형형/부정 부사('못', '안', '이', '그', '저', '한')일 때 뒷말과 결합 선호
          if (endClean == '못' ||
              endClean == '안' ||
              endClean == '이' ||
              endClean == '그' ||
              endClean == '저' ||
              endClean == '한') {
            cost += 26.0;
          }
        }

        final candidateTotal = cost + dp[j + 1];
        if (candidateTotal < dp[i]) {
          dp[i] = candidateTotal;
          nextBreak[i] = j + 1;
        }
      }
    }

    final lines = <String>[];
    var cursor = 0;
    while (cursor < n) {
      var end = nextBreak[cursor];
      if (end <= cursor) end = cursor + 1;
      lines.add(words.sublist(cursor, end).join(' '));
      cursor = end;
    }
    return lines.join('\n');
  }

  static List<String> _splitOverlongWord(
    String word,
    double maxWidth,
    TextWidthMeasure measureWidth,
  ) {
    final chunks = <String>[];
    final buf = StringBuffer();
    for (final rune in word.runes) {
      final ch = String.fromCharCode(rune);
      final next = '${buf.toString()}$ch';
      if (buf.isNotEmpty && measureWidth(next) > maxWidth) {
        chunks.add(buf.toString());
        buf.clear();
      }
      buf.write(ch);
    }
    if (buf.isNotEmpty) {
      chunks.add(buf.toString());
    }
    return chunks;
  }
}
