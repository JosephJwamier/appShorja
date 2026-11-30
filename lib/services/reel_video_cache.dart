import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Reel videos kept on the phone, so a reel watched or preloaded is not
/// downloaded again: scrolling back plays at once, and the viewer's data
/// plan pays once per reel, not once per view.
///
/// Bounded by count, not bytes (the package has no byte cap): a compressed
/// reel is ~20–28 MB, so 12 files is roughly 300 MB at most. A week is long
/// enough for "the reel I saw yesterday" and short enough that the phone
/// does not carry last month's feed.
class ReelVideoCache {
  ReelVideoCache._();

  static final CacheManager _manager = CacheManager(Config(
    'reelVideos',
    stalePeriod: const Duration(days: 7),
    maxNrOfCacheObjects: 12,
  ));

  /// The video already on the phone, or null. Never touches the network.
  static Future<File?> cached(String url) async {
    try {
      final info = await _manager.getFileFromCache(url);
      return info?.file;
    } catch (_) {
      return null;
    }
  }

  /// Downloads into the cache (or returns what is there). Two callers for
  /// the same URL share one download.
  static Future<File?> fetch(String url) {
    return _inFlight.putIfAbsent(url, () async {
      try {
        return await _manager.getSingleFile(url);
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(url);
      }
    });
  }

  static final Map<String, Future<File?>> _inFlight = {};

  /// Preload without waiting: the reel after next is on the phone before
  /// the viewer reaches it.
  static void prefetch(String url) {
    if (url.isEmpty) return;
    fetch(url);
  }
}
