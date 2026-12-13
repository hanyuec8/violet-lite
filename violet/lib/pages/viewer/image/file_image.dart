// This source code is a part of Project Violet.
// Copyright (C) 2020-2024. violet-team. Licensed under the Apache-2.0 License.

import 'dart:async';
import 'dart:io';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:violet/pages/segment/platform_navigator.dart';
import 'package:violet/pages/viewer/overlay/translated_bubble_overlay.dart';
import 'package:violet/pages/viewer/vertical_viewer_page.dart';
import 'package:violet/pages/viewer/viewer_controller.dart';
import 'package:violet/settings/settings.dart';
import 'package:violet/settings/settings_wrapper.dart';
import 'package:violet/pages/viewer/image/image_crop_bookmark.dart';

class FileImage extends StatefulWidget {
  final String getxId;
  final String path;
  final double? cachedHeight;
  final DoubleCallback? heightCallback;
  final int index;

  const FileImage({
    super.key,
    required this.getxId,
    required this.path,
    this.heightCallback,
    this.cachedHeight,
    required this.index,
  });

  @override
  State<FileImage> createState() => _FileImageState();
}

class _FileImageState extends State<FileImage> {
  late final ViewerController c;
  late double _placeholderHeight;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();

    c = Get.find(tag: widget.getxId);

    if (widget.cachedHeight != null && widget.cachedHeight! > 0) {
      _placeholderHeight = widget.cachedHeight!;
    } else {
      _placeholderHeight = 300;
    }
  }

  @override
  void dispose() {
    clearMemoryImageCache(widget.path);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = ExtendedImage.file(
      File(widget.path),
      fit: BoxFit.fitWidth,
      width: double.infinity,
      imageCacheName: widget.path,
      filterQuality: SettingsWrapper.getImageQuality(c.imgQuality.value),
      cacheWidth: Settings.useLowPerf.value
          ? (MediaQuery.of(context).size.width * 2.0).toInt()
          : null,
      clearMemoryCacheWhenDispose: true,
      loadStateChanged: _loadStateChanged,
    );

    return GestureDetector(
      child: image,
      onLongPress: () {
        PlatformNavigator.navigateSlide(
          context,
          ImageCropBookmark(
            url: widget.path,
            articleId: c.articleId,
            page: widget.index,
            isNetworkImage: false,
          ),
        );
      },
    );
  }

  Widget _loadStateChanged(ExtendedImageState state) {
    if (state.extendedImageLoadState == LoadState.loading) {
      return SizedBox(
        height: _placeholderHeight,
        child: const Center(
          child: SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(),
          ),
        ),
      );
    }

    final ImageInfo? imageInfo = state.extendedImageInfo;
    if (imageInfo != null && !_loaded) {
      _loaded = true;
      unawaited(c.translatePageIfEnabled(widget.index, filePath: widget.path));
      if (widget.heightCallback != null) {
        final width = MediaQuery.of(context).size.width;
        final aspectRatio = imageInfo.image.width / imageInfo.image.height;
        widget.heightCallback!(width / aspectRatio);
      }
    }

    return Stack(
      fit: StackFit.passthrough,
      children: [
        state.completedWidget,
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
