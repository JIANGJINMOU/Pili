import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/pages/short_video/recommendation/user_profile.dart';

/// One write queue across page/controller instances, including settings-only
/// clears after leaving playback. Snapshot before enqueueing mutable profiles.
class RecommendationStorage {
  static const key = 'shortVideoRecommendationProfileV1';
  static final shared = RecommendationStorage();
  static Future<void> _pending = Future.value();

  // Controllers sharing a store must mutate the same profile between writes.
  ShortVideoProfile? _profile;
  ShortVideoProfile get profile => _profile ??= read();
  int _revision = 0;
  int get revision => _revision;

  void _invalidate() {
    // A synchronous read during the queued delete must not reload old data.
    _profile = ShortVideoProfile();
    _revision++;
  }

  Future<void> clearProfile() {
    // Injected stores can override clear() without touching Hive.
    if (!identical(this, shared)) _invalidate();
    return clear();
  }

  ShortVideoProfile read() =>
      ShortVideoProfile.fromMap(GStorage.localCache.get(key));

  Future<void> _enqueue(Future<void> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.catchError((Object _) {});
    return result;
  }

  Future<void> save(ShortVideoProfile profile) {
    final snapshot = profile.toMap();
    return _enqueue(() => GStorage.localCache.put(key, snapshot));
  }

  Future<void> clear() {
    // Settings can clear Hive through a fresh store after all pages close.
    shared._invalidate();
    return _enqueue(() => GStorage.localCache.delete(key));
  }
}
