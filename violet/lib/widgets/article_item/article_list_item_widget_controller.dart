// This source code is a part of Project Violet.
// Copyright (C) 2020-2024. violet-team. Licensed under the Apache-2.0 License.

import 'dart:math';

import 'package:flare_flutter/flare_controls.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:html_unescape/html_unescape.dart';
import 'package:intl/intl.dart';
import 'package:violet/database/query.dart';
import 'package:violet/database/user/bookmark.dart';
import 'package:violet/database/user/download.dart';
import 'package:violet/database/user/record.dart';
import 'package:violet/model/article_list_item.dart';
import 'package:violet/pages/common/utils.dart';
import 'package:violet/settings/settings.dart';

class ArticleListItemWidgetController extends GetxController {
  final ArticleListItem articleListItem;
  late final Rx<QueryResult> currentQueryResult;

  var disposed = false;

  var isBookmarked = false.obs;
  var isDownloaded = false.obs;

  var isLatestRead = false.obs;
  var latestReadPage = 0.obs;

  final RxString artistRx = ''.obs;
  final RxString titleRx = ''.obs;
  final RxString dateTimeRx = ''.obs;

  String get artist => artistRx.value;
  String get title => titleRx.value;
  String get dateTime => dateTimeRx.value;

  RxString thumbnail = ''.obs;
  RxInt imageCount = 0.obs;
  RxMap<String, String> headers = RxMap();

  late double thisWidth;
  RxDouble thisHeight = double.nan.obs;

  var pad = 0.0.obs;
  var scale = 1.0.obs;
  bool onScaling = false;

  FlareControls? flareController;

  GlobalKey bodyKey = GlobalKey();

  ArticleListItemWidgetController(this.articleListItem) {
    currentQueryResult = Rx<QueryResult>(articleListItem.queryResult);

    if (!Settings.simpleItemWidgetLoadingIcon.value) {
      flareController = FlareControls();
    }

    setSize();
    checkIsBookmarked();
    checkIsDownloaded();
    Download.downloadVersion.addListener(checkIsDownloaded);
    checkLastRead();
    initTexts();
    setProvider();
  }

  @override
  void onClose() {
    disposed = true;
    Download.downloadVersion.removeListener(checkIsDownloaded);
    super.onClose();
  }


  void setSize() {
    if (articleListItem.showDetail) {
      thisWidth = articleListItem.width - 16;
      if (!articleListItem.showUltra) {
        thisHeight.value = 130.0;
      } else {
        Future.delayed(const Duration(milliseconds: 500)).then((value) {
          if (bodyKey.currentContext != null && !disposed) {
            if (Settings.useTabletMode.value) {
              thisHeight.value = max(
                220.0,
                bodyKey.currentContext!.size!.height,
              );
            } else {
              thisHeight.value = bodyKey.currentContext!.size!.height;
            }
          }
        });
      }
    } else {
      thisWidth =
          articleListItem.width - (articleListItem.addBottomPadding ? 100 : 0);
      if (articleListItem.addBottomPadding) {
        thisHeight.value = 500.0;
      } else {
        thisHeight.value = articleListItem.width * 4 / 3;
      }
    }
  }

  void checkIsBookmarked() {
    Bookmark.getInstance().then((value) async {
      isBookmarked.value = await value.isBookmark(
        articleListItem.queryResult.id(),
      );
    });
  }

  void checkIsDownloaded() {
    Download.getInstance().then((value) {
      if (disposed) return;
      isDownloaded.value = value.isDownloadedArticle(
        articleListItem.queryResult.id(),
        false,
      );
    });
  }

  void checkLastRead() {
    User.getInstance().then((user) async {
      final userLog = await user.getUserLog();
      final id = articleListItem.queryResult.id();
      final idStr = id.toString();

      final candidates = userLog.where(
        (e) =>
            e.articleId() == idStr &&
            e.lastPage() != null &&
            (e.lastPage()! > 1 || (imageCount.value == 1 && e.lastPage()! >= 1)),
      );
      if (candidates.isEmpty) return;

      final bookmark = await Bookmark.getInstance();
      final bookmarkArticle = await bookmark.getBookmarkArticle(id);

      final latestLog = candidates.first;
      if (!User.isProgressValid(latestLog, bookmarkArticle)) return;

      isLatestRead.value = true;
      latestReadPage.value = latestLog.lastPage()!;
    });
  }

  void initTexts() {
    final qr = currentQueryResult.value;
    final rawArtists = qr.artists()?.toString() ?? 'N/A';
    var a = rawArtists
        .split('|')
        .where((x) => x.isNotEmpty)
        .join(',');

    if (a.isEmpty || a == 'N/A') {
      var group = _firstPipeValue(qr.groups()?.toString());
      if (group != '') a = group;
    }
    artistRx.value = a;

    final rawTitle = qr.title()?.toString();
    titleRx.value = HtmlUnescape().convert(
      (rawTitle == null || rawTitle.isEmpty) ? '#${qr.id()}' : rawTitle,
    );
    dateTimeRx.value = qr.getDateTime() != null
        ? DateFormat(
            'yyyy/MM/dd HH:mm',
          ).format(qr.getDateTime()!.toLocal())
        : '';
  }

  Future<void> setProvider() async {
    try {
      final provider = await getImageProvider(currentQueryResult.value);

      thumbnail.value = await provider.getThumbnailUrl();
      headers.value = await provider.getHeader(0);
      imageCount.value = provider.length();
    } catch (_) {}
  }

  String _firstPipeValue(String? value) {
    if (value == null) return '';
    return value.split('|').where((item) => item.isNotEmpty).firstOrNull ?? '';
  }
}
