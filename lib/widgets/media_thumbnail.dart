import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/quality_option.dart';
import '../services/extractor_service.dart';
import '../theme/app_theme.dart';

/// Renders a 16:9 media thumbnail with browser User-Agent headers,
/// automatic YouTube fallback (`maxresdefault` -> `hqdefault` -> `mqdefault`),
/// shimmer loading state, and an indigo-cyan gradient placeholder.
class MediaThumbnail extends StatefulWidget {
  const MediaThumbnail({
    super.key,
    required this.thumbnailUrl,
    this.mediaId,
    this.source,
    this.borderRadius = 14,
    this.iconSize = 44,
  });

  final String? thumbnailUrl;
  final String? mediaId;
  final MediaSourceType? source;
  final double borderRadius;
  final double iconSize;

  @override
  State<MediaThumbnail> createState() => _MediaThumbnailState();
}

class _MediaThumbnailState extends State<MediaThumbnail> {
  late List<String> _candidates;
  int _candidateIndex = 0;

  @override
  void initState() {
    super.initState();
    _candidates = _buildCandidates();
  }

  @override
  void didUpdateWidget(covariant MediaThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thumbnailUrl != widget.thumbnailUrl ||
        oldWidget.mediaId != widget.mediaId ||
        oldWidget.source != widget.source) {
      _candidates = _buildCandidates();
      _candidateIndex = 0;
    }
  }

  List<String> _buildCandidates() {
    final list = <String>[];
    void addUnique(String? url) {
      if (url != null && url.trim().isNotEmpty && !list.contains(url.trim())) {
        list.add(url.trim());
      }
    }

    addUnique(widget.thumbnailUrl);

    if (widget.source == MediaSourceType.youtube &&
        widget.mediaId != null &&
        widget.mediaId!.isNotEmpty) {
      final id = widget.mediaId!;
      addUnique('https://i.ytimg.com/vi/$id/maxresdefault.jpg');
      addUnique('https://i.ytimg.com/vi/$id/hqdefault.jpg');
      addUnique('https://i.ytimg.com/vi/$id/mqdefault.jpg');
    }

    return list;
  }

  void _advanceFallback() {
    if (!mounted) return;
    if (_candidateIndex + 1 < _candidates.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _candidateIndex++);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentUrl = _candidateIndex < _candidates.length
        ? _candidates[_candidateIndex]
        : null;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: currentUrl == null
            ? _placeholder()
            : CachedNetworkImage(
                key: ValueKey(currentUrl),
                imageUrl: currentUrl,
                memCacheWidth: 480,
                memCacheHeight: 270,
                httpHeaders: const {
                  'User-Agent': ExtractorService.defaultMobileUserAgent,
                },
                fit: BoxFit.cover,
                placeholder: (_, __) => _shimmerPlaceholder(),
                errorWidget: (_, __, ___) {
                  if (_candidateIndex + 1 < _candidates.length) {
                    _advanceFallback();
                    return _shimmerPlaceholder();
                  }
                  return _placeholder();
                },
              ),
      ),
    );
  }

  Widget _shimmerPlaceholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.darkSecondaryBg, AppColors.darkInput],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.violet,
          ),
        ),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.darkSurface, AppColors.deepPurple],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.darkBg.withValues(alpha: 0.45),
            shape: BoxShape.circle,
            border: Border.all(
              color: AppColors.lavender.withValues(alpha: 0.35),
            ),
          ),
          child: Icon(
            Icons.play_arrow_rounded,
            color: AppColors.darkText.withValues(alpha: 0.9),
            size: widget.iconSize * 0.65,
          ),
        ),
      ),
    );
  }
}
