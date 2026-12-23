// This source code is a part of Project Violet.
// Copyright (C) 2020-2024. violet-team. Licensed under the Apache-2.0 License.

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:violet/component/app_cache_manager.dart';
import 'package:violet/log/log.dart';
import 'package:violet/pages/segment/platform_navigator.dart';
import 'package:violet/pages/viewer/overlay/translated_bubble_overlay.dart';
import 'package:violet/pages/viewer/viewer_controller.dart';
import 'package:violet/settings/settings.dart';
import 'package:violet/settings/settings_wrapper.dart';
import 'package:violet/pages/viewer/image/image_crop_bookmark.dart';
import 'package:violet/pages/viewer/vertical_viewer_page.dart';

typedef VImageWidgetBuilder =
    Widget Function(BuildContext context, Widget child);

typedef VProgressIndicatorBuilder =
    Widget Function(
      BuildContext context,
      String url,
      DownloadProgress progress,
    );

typedef VLoadingErrorWidgetBuilder =
    Widget Function(BuildContext context, String url, dynamic error);

class ProviderImage extends StatefulWidget {
  final String getxId;
  final Key? imgKey;
  final String imgUrl;
  final Map<String, String>? imgHeader;
  final VImageWidgetBuilder? imageWidgetBuilder;
  final DoubleCallback? heightCallback;
  final int index;

  const ProviderImage({
    super.key,
    required this.getxId,
    this.imgKey,
    required this.imgUrl,
    required this.imgHeader,
    this.imageWidgetBuilder,
    this.heightCallback,
    required this.index,
  });

  @override
  State<ProviderImage> createState() => _ProviderImageState();
}

class _ProviderImageState extends State<ProviderImage> {
  late final ViewerController c;
  bool _loaded = false;
  bool _isRefreshing = false;
  bool _autoRefreshScheduled = false;
  int _autoRefreshAttempts = 0;
  static const int _maxAutoRefreshAttempts = 2;

  @override
  void initState() {
    super.initState();
    c = Get.find(tag: widget.getxId);
  }

  @override
  void dispose() {
    clearMemoryImageCache(widget.imgUrl);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = ExtendedImage.network(
      widget.imgUrl,
      key: widget.imgKey,
      headers: widget.imgHeader,
      cacheMaxAge: AppCacheManager.viewerCacheMaxAge,
      retries: 8,
      timeRetry: const Duration(milliseconds: 400),
      fit: BoxFit.cover,
      filterQuality: SettingsWrapper.imageQuality,
      clearMemoryCacheWhenDispose: true,
      clearMemoryCacheIfFailed: true,
      handleLoadingProgress: true,
      loadStateChanged: _loadStateChanged,
      cacheHeight: Settings.useLowPerf.value
          ? (MediaQuery.of(context).size.width * 2.0).toInt()
          : null,
    );

    return GestureDetector(
      child: image,
      onLongPress: () {
        PlatformNavigator.navigateSlide(
          context,
          ImageCropBookmark(
            url: widget.imgUrl,
            headers: widget.imgHeader,
            articleId: c.articleId,
            page: widget.index,
            isNetworkImage: true,
          ),
        );
      },
    );
  }

  Future<void> _handleManualRefresh() async {
    if (_isRefreshing) return;
    _autoRefreshAttempts = 0;
    _autoRefreshScheduled = false;
    setState(() {
      _isRefreshing = true;
    });
    await c.refreshPageImage(widget.index);
    if (mounted) {
      setState(() {
        _isRefreshing = false;
      });
    }
  }

  void _scheduleAutoRefresh() {
    if (_autoRefreshScheduled ||
        _isRefreshing ||
        _autoRefreshAttempts >= _maxAutoRefreshAttempts) {
      return;
    }
    _autoRefreshScheduled = true;
    _autoRefreshAttempts++;
    final attempt = _autoRefreshAttempts;
    Future.delayed(Duration(milliseconds: 400 * attempt), () async {
      if (!mounted || !c.onSession.value) return;
      await c.refreshPageImage(widget.index);
      if (mounted) {
        setState(() {
          _autoRefreshScheduled = false;
        });
      }
    });
  }

  Widget _loadStateChanged(ExtendedImageState state) {
    if (state.extendedImageLoadState == LoadState.failed) {
      Logger.error(
        '[viewer-provider_image] URL: ${widget.imgUrl}\nE: ${state.lastException}',
      );
      _scheduleAutoRefresh();

      final Widget centerChild = (_isRefreshing || _autoRefreshScheduled)
          ? const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : IconButton(
              icon: Icon(Icons.refresh, color: Settings.majorColor.value),
              onPressed: _handleManualRefresh,
            );

      return SizedBox(
        height: c.estimatedImgHeight[widget.index] != 0
            ? c.estimatedImgHeight[widget.index]
            : 300,
        child: Center(
          child: SizedBox(width: 50, height: 50, child: centerChild),
        ),
      );
    }

    final ImageInfo? imageInfo = state.extendedImageInfo;
    if ((state.extendedImageLoadState == LoadState.completed ||
            imageInfo != null) &&
        !_loaded) {
      _loaded = true;
      c.isImageLoaded[widget.index] = true;
      unawaited(
        c.translatePageIfEnabled(widget.index, imageUrl: widget.imgUrl),
      );
      if (imageInfo != null && widget.heightCallback != null) {
        final width = MediaQuery.of(context).size.width;
        final aspectRatio = imageInfo.image.width / imageInfo.image.height;
        final height = (width / aspectRatio - 1.5).floor().toDouble();
        widget.heightCallback!(height);
      }
      final base = widget.imageWidgetBuilder != null
          ? widget.imageWidgetBuilder!(context, state.completedWidget)
          : state.completedWidget;
      return _withTranslationOverlay(base);
    } else if (state.extendedImageLoadState == LoadState.loading) {
      return SizedBox(
        height: c.estimatedImgHeight[widget.index] != 0
            ? c.estimatedImgHeight[widget.index]
            : 300,
        child: Center(
          child: SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
              value: state.loadingProgress == null
                  ? null
                  : state.loadingProgress!.cumulativeBytesLoaded /
                        state.loadingProgress!.expectedTotalBytes!,
            ),
          ),
        ),
      );
    }

    c.isImageLoaded[widget.index] = true;

    return _withTranslationOverlay(state.completedWidget);
  }

  Widget _withTranslationOverlay(Widget child) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: Obx(() {
            if (!c.onDeviceTranslation.value) {
              return const SizedBox.shrink();
            }
            return TranslatedBubbleOverlay(
              report: c.pageTranslations[widget.index],
              showOriginal: c.showOriginalText.value,
              fit: BoxFit.fill,
            );
          }),
        ),
      ],
    );
  }
}
