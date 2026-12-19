import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

class MemoryManager {
  /// Strictly bounds Flutter's decoded in-memory image cache so Webtoon/high-res
  /// manga reading never bloats RAM on low-memory Android phones or Windows PCs.
  static void applyImageCacheBudgetMb(int maxMb) {
    final safeMb = maxMb.clamp(40, 250);
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSizeBytes = safeMb * 1024 * 1024;
    // Also cap decoded image count to prevent retaining hundreds of thumbnails
    cache.maximumSize = (safeMb * 2).clamp(80, 400);
  }

  static double get currentImageCacheMb {
    return PaintingBinding.instance.imageCache.currentSizeBytes / (1024 * 1024);
  }

  static int get currentCachedImageCount {
    return PaintingBinding.instance.imageCache.currentSize;
  }

  static Future<void> clearAllCaches() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await DefaultCacheManager().emptyCache();
  }
}
