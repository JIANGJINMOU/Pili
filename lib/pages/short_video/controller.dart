import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/connectivity_utils.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/user_whitelist.dart';
import 'package:PiliPlus/utils/video_utils.dart';

import 'dart:async';
import 'dart:io' show Platform;

import 'package:PiliPlus/pages/short_video/search_feed.dart';

import 'package:PiliPlus/pages/short_video/creator_feed.dart';
import 'package:PiliPlus/pages/short_video/launch.dart';

import 'package:PiliPlus/pages/short_video/recommendation/candidate.dart';
import 'package:PiliPlus/pages/short_video/recommendation/user_profile.dart';
import 'package:PiliPlus/pages/short_video/recommendation/recommendation_engine.dart';
import 'package:PiliPlus/pages/short_video/recommendation/recommendation_storage.dart';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/utils/extension/dimension_ext.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/extension/iterable_ext.dart';
import 'package:PiliPlus/utils/playback_quality.dart';
import 'package:PiliPlus/pages/short_video/preferences.dart';
import 'package:get/get.dart';

class ShortVideoSource {
  const ShortVideoSource({
    required this.url,
    required this.cid,
    required this.isVertical,
    this.aspectRatio,
    this.quality = 64,
    this.qualityUrls = const {},
    this.volume,
  });

  final String url;
  final int cid;
  final bool isVertical;
  final double? aspectRatio;
  double get displayAspectRatio =>
      aspectRatio != null && aspectRatio!.isFinite && aspectRatio! > 0
      ? aspectRatio!
      : (isVertical ? 9 / 16 : 16 / 9);
  final int quality;
  final Map<int, String> qualityUrls;
  final Volume? volume;

  int qualityFor(int preferred) => qualityUrls.isEmpty
      ? quality
      : qualityUrls.keys
            .toList(growable: false)
            .findTargetMedia(
              (e) => e,
              preferred,
            );
}

class ShortVideoController extends GetxController {
  static final instances = <ShortVideoController>{};
  ShortVideoController({
    this.preferences = const ShortVideoPreferences(),
    Future<LoadingState<List<BaseRcmdVideoItemModel>>> Function(int)?
    metadataLoader,
    this.sourceResolver,
    this.initialLaunch,
    this.creatorFeedFactory = CreatorVideoFeed.new,
    this.searchFeedFactory = ShortVideoSearchFeed.new,
    RecommendationStorage? storage,
    RecommendationEngine? engine,
  }) : _metadataLoader =
           metadataLoader ??
           ((index) => VideoHttp.rcmdVideoListApp(freshIdx: index)),
       _storage = storage ?? RecommendationStorage(),
       _engine = engine ?? RecommendationEngine();

  final ShortVideoLaunch? initialLaunch;
  ShortVideoLaunch? _launch;
  CreatorVideoFeed? _creatorFeed;
  final CreatorVideoFeed Function(int, int) creatorFeedFactory;
  bool get isCreatorFeed => _creatorFeed != null;
  ShortVideoSearchFeed? searchFeed;
  bool get isSearchFeed => searchFeed != null;
  String? get searchQuery => searchFeed?.query;
  final ShortVideoSearchFeed Function(String) searchFeedFactory;
  Duration _launchPosition = Duration.zero;
  final launchRevision = 0.obs;

  bool isExplicitVideo(BaseRcmdVideoItemModel item) =>
      _launch != null &&
      _launch!.item.aid == item.aid &&
      _launch!.item.cid == item.cid;

  Duration takeInitialPosition(BaseRcmdVideoItemModel item) {
    if (!isExplicitVideo(item)) return Duration.zero;
    final position = _launchPosition;
    _launchPosition = Duration.zero;
    return position;
  }

  /// Invalidate old recommendation requests before replacing the current item.
  /// Explicit selections bypass recommendation-only orientation/history filters.
  void startFrom(ShortVideoLaunch launch) {
    if (isClosed) return;
    _feedEpoch++;
    _refreshingVertical = null;
    _refill = null;
    _pool.clear();
    _sourceCache.clear();
    if (launch.creatorMid != null ||
        isCreatorFeed ||
        isSearchFeed ||
        launch.searchFeed != null) {
      _queued.clear();
    }
    _queued.add(launch.item.aid!);
    searchFeed = launch.searchFeed;
    if (launch.searchItems != null) {
      _queued.addAll(launch.searchItems!.map((item) => item.aid!));
    }
    _creatorFeed = launch.creatorMid == null
        ? null
        : creatorFeedFactory(launch.creatorMid!, launch.item.aid!);
    while (_queued.length > 1000) {
      _queued.remove(_queued.first);
    }
    _launch = launch;
    _launchPosition = launch.position < Duration.zero
        ? Duration.zero
        : launch.position;
    isInitialLoading.value = false;
    isLoadingMore.value = false;
    errorMessage.value = null;
    loadMoreError.value = null;
    items.assignAll(launch.searchItems ?? [launch.item]);
    launchRevision.value++;
  }

  ShortVideoPreferences preferences;
  final Future<LoadingState<List<BaseRcmdVideoItemModel>>> Function(int)
  _metadataLoader;
  final Future<ShortVideoSource> Function(BaseRcmdVideoItemModel)?
  sourceResolver;
  final RecommendationStorage _storage;
  final RecommendationEngine _engine;
  ShortVideoProfile? _profile;
  ShortVideoProfile get profile => _profile ??= _storage.read();
  final items = <BaseRcmdVideoItemModel>[].obs;
  final isInitialLoading = false.obs;
  final isLoadingMore = false.obs;
  final errorMessage = RxnString();
  final loadMoreError = RxnString();
  final _pool = <int, ShortVideoCandidate>{};
  final _queued = <int>{};
  final Map<int, Future<ShortVideoSource>> _sourceCache = {};
  int _freshIdx = 0;
  (bool, bool)? _refreshingVertical;
  int _feedEpoch = 0;
  Future<void>? _refill;
  int _refillEpoch = -1;
  Future<void> _writes = Future.value();
  int profileRevision = 0;
  int get candidateCount => _pool.length;
  int get sourceCacheCount => _sourceCache.length;

  @override
  void onInit() {
    super.onInit();
    instances.add(this);
    if (preferences.enabled) {
      if (initialLaunch case final launch?) {
        startFrom(launch);
      } else {
        unawaited(refreshFeed());
      }
    }
  }

  void recordExposure(BaseRcmdVideoItemModel item) {
    if (isClosed || item.aid == null) return;
    profile.seen(ShortVideoCandidate(item));
    _save();
  }

  void recordWeight(
    BaseRcmdVideoItemModel item,
    double weight, {
    int? revision,
  }) {
    // Item disposal may checkpoint after Get closes this page's controller.
    // But a pre-clear watch session must never repopulate the cleared profile.
    if ((revision != null && revision != profileRevision) ||
        !preferences.personalized ||
        weight == 0 ||
        item.aid == null) {
      return;
    }
    profile.apply(ShortVideoCandidate(item), weight);
    _save();
  }

  void dislike(BaseRcmdVideoItemModel item) {
    if (item.aid == null) return;
    profile.dislike(ShortVideoCandidate(item));
    _pool.remove(item.aid);
    if (preferences.personalized) profile.apply(ShortVideoCandidate(item), -20);
    _save();
  }

  // Serialize snapshots and clear operations so an older write cannot restore
  // a profile after the user clears it. No periodic/per-frame disk writes.
  void _save() {
    // Storage snapshots before enqueueing; avoid serializing the bounded
    // profile twice for every exposure/interaction.
    _writes = _storage.save(profile).catchError((Object _) {});
  }

  Future<void> clearProfile() {
    _profile = ShortVideoProfile();
    profileRevision++;
    // Clearing learned history must not clear the visible queue's identity
    // set: the upstream feed may return these videos again on the next refill.
    _queued
      ..clear()
      ..addAll(items.map((item) => item.aid).whereType<int>());
    final clearing = _storage.clear();
    _writes = clearing.catchError((Object _) {});
    return clearing;
  }

  Future<void> get flushProfile => _writes;

  /// Exit search mode and return to the recommendation feed in-place.
  Future<void> exitSearch() async {
    if (isClosed || !isSearchFeed) return;
    _feedEpoch++;
    searchFeed = null;
    _creatorFeed = null;
    _launch = null;
    _launchPosition = Duration.zero;
    _refreshingVertical = null;
    _refill = null;
    _pool.clear();
    _sourceCache.clear();
    _queued.clear();
    items.clear();
    launchRevision.value++;
    await refreshFeed();
  }

  Future<void> refreshFeed() async {
    if (isSearchFeed) {
      if (isInitialLoading.value || isClosed) return;
      final epoch = ++_feedEpoch;
      searchFeed = searchFeedFactory(searchQuery!);
      isInitialLoading.value = true;
      isLoadingMore.value = false;
      errorMessage.value = loadMoreError.value = null;
      _queued.clear();
      try {
        final next = await searchFeed!.load();
        if (isClosed || epoch != _feedEpoch) return;
        items.assignAll(next);
        _sourceCache.clear();
        _queued.addAll(next.map((item) => item.aid!));
        if (next.isEmpty) errorMessage.value = '暂无标题或标签匹配的视频';
        launchRevision.value++;
      } catch (_) {
        if (!isClosed && epoch == _feedEpoch) errorMessage.value = '搜索失败，点击重试';
      } finally {
        if (!isClosed && epoch == _feedEpoch) isInitialLoading.value = false;
      }
      return;
    }
    if (isCreatorFeed && _launch != null) {
      startFrom(_launch!);
      await loadMore();
      return;
    }
    if (isClosed ||
        !preferences.enabled ||
        _refreshingVertical ==
            (preferences.onlyVertical, preferences.onlyHorizontal)) {
      return;
    }
    _refreshingVertical = (
      preferences.onlyVertical,
      preferences.onlyHorizontal,
    );
    final epoch = ++_feedEpoch;
    isLoadingMore.value = false;
    isInitialLoading.value = true;
    errorMessage.value = null;
    loadMoreError.value = null;
    _pool.clear();
    _freshIdx = 0;
    try {
      // Cold entry should not wait for 2-3 recommendation requests to fill a
      // ranking pool. Start with the first eligible batch, refill on demand.
      await _ensurePool(epoch, items.isEmpty ? 1 : 30);
      if (isClosed || epoch != _feedEpoch) return;
      final next = _select();
      if (next.isEmpty) {
        errorMessage.value =
            preferences.onlyHorizontal || preferences.onlyVertical
            ? '暂无已标注${preferences.onlyHorizontal ? '横屏' : '竖屏'}的视频，可将推荐视频方向改为“全部”后重试'
            : '暂时没有新的视频，请稍后重试';
        if (items.isNotEmpty) loadMoreError.value = errorMessage.value;
      } else {
        _sourceCache.clear();
        items.assignAll(next);
      }
    } catch (error) {
      if (!isClosed && epoch == _feedEpoch) {
        errorMessage.value = _friendlyError(error);
        if (items.isNotEmpty) loadMoreError.value = errorMessage.value;
      }
    } finally {
      if (epoch == _feedEpoch) {
        _refreshingVertical = null;
        if (!isClosed) isInitialLoading.value = false;
      }
    }
  }

  Future<void> _ensurePool(int epoch, int target) {
    if (_refill != null && _refillEpoch == epoch) return _refill!;
    _refillEpoch = epoch;
    late final Future<void> request;
    request = _fillPool(epoch, target).whenComplete(() {
      if (identical(_refill, request)) _refill = null;
    });
    _refill = request;
    return request;
  }

  bool _isGloballyBlocked(BaseRcmdVideoItemModel item) {
    try {
      final mid = item.owner.mid;
      if (mid != null &&
          !UserWhitelist.contains(mid) &&
          GlobalData().blackMids.contains(mid)) {
        return true;
      }
      if (RecommendFilter.filterWithExempt(item)) {
        return true;
      }
    } catch (_) {
      // Allow isolated unit tests without opened Hive settings boxes.
    }
    return false;
  }

  Future<void> _fillPool(int epoch, int target) async {
    final orientationFiltered =
        preferences.onlyVertical || preferences.onlyHorizontal;
    final maxBatches = orientationFiltered ? 8 : 3;
    var emptyBatches = 0;
    for (var batch = 0; batch < maxBatches && _pool.length < target; batch++) {
      final result = await _metadataLoader(_freshIdx++);
      if (isClosed || epoch != _feedEpoch) return;
      if (result case Success(:final response)) {
        final before = _pool.length;
        for (final item in response) {
          if (!ShortVideoCandidate.playable(item) ||
              _queued.contains(item.aid) ||
              profile.recent.contains(item.aid) ||
              profile.disliked.contains(item.aid) ||
              _isGloballyBlocked(item)) {
            continue;
          }
          final candidate = ShortVideoCandidate(item);
          if (!preferences.acceptOrientation(candidate.vertical)) continue;
          _pool.putIfAbsent(candidate.aid, () => candidate);
          if (_pool.length >= 100) break;
        }
        if (_pool.length == before) {
          emptyBatches++;
          if (emptyBatches >= 3) break;
        } else {
          emptyBatches = 0;
        }
      } else {
        if (_pool.isEmpty) throw StateError('推荐加载失败，请重试');
        break;
      }
    }
  }

  List<BaseRcmdVideoItemModel> _select() {
    final selected = _engine.select(
      _pool.values,
      profile,
      personalized: preferences.personalized,
      history: items
          .skip((items.length - 8).clamp(0, items.length))
          .map(ShortVideoCandidate.new)
          .toList(),
    );
    for (final candidate in selected) {
      _pool.remove(candidate.aid);
      _queued.add(candidate.aid);
      while (_queued.length > 1000) {
        _queued.remove(_queued.first);
      }
    }
    return selected.map((c) => c.item).toList();
  }

  Future<void> loadMore() async {
    if (isClosed ||
        !preferences.enabled ||
        isLoadingMore.value ||
        isInitialLoading.value) {
      return;
    }
    isLoadingMore.value = true;
    final epoch = _feedEpoch;
    loadMoreError.value = null;
    try {
      if (searchFeed case final feed?) {
        final next = await feed.load();
        if (isClosed || epoch != _feedEpoch) return;
        _appendFeedItems(next);
        if (next.isEmpty || feed.ended) {
          loadMoreError.value = feed.ended ? '已加载全部匹配视频' : '暂无更多匹配视频，点击继续查找';
        }
        return;
      }
      if (_creatorFeed case final feed?) {
        final next = await feed.load();
        if (isClosed || epoch != _feedEpoch) return;
        _appendFeedItems(next);
        if (feed.ended) loadMoreError.value = '已看完这位UP主的视频';
        return;
      }
      if (_pool.length < 20) await _ensurePool(epoch, 60);
      if (isClosed || epoch != _feedEpoch) return;
      final next = _select();
      if (next.isEmpty) {
        loadMoreError.value = '暂时没有新的视频，点击重试';
      } else {
        items.addAll(next);
      }
    } catch (_) {
      if (!isClosed && epoch == _feedEpoch) loadMoreError.value = '加载更多失败，点击重试';
    } finally {
      if (!isClosed && epoch == _feedEpoch) isLoadingMore.value = false;
    }
  }

  void _appendFeedItems(List<BaseRcmdVideoItemModel> next) {
    items.addAll(next.where((v) => _queued.add(v.aid!)));
    while (_queued.length > 1000) {
      _queued.remove(_queued.first);
    }
  }

  /// Called only while settled; the view rebases its PageController by this count.
  int trimBefore(int index) {
    if (index < 30) return 0;
    final removed = index - 1;
    items.removeRange(0, removed);
    return removed;
  }

  void onPageChanged(int index) {
    if (index >= items.length - 6) {
      unawaited(loadMore());
    } else if (!isCreatorFeed &&
        !isSearchFeed &&
        _pool.length < 20 &&
        !isInitialLoading.value &&
        preferences.enabled) {
      // Metadata only: refill before the visible queue reaches its tail.
      unawaited(_ensurePool(_feedEpoch, 60).catchError((Object _) {}));
    }
    prefetchAround(index);
  }

  @override
  void onClose() {
    instances.remove(this);
    _feedEpoch++;
    _sourceCache.clear();
    _pool.clear();
    super.onClose();
  }

  // Cache maintenance only. The page's cancellable scheduler is the sole
  // preload owner; ranking candidates never resolves playback URLs.
  void prefetchAround(int index) {
    final nearby = items
        .skip((index - 2).clamp(0, items.length))
        .take(6)
        .map((item) => item.aid)
        .toSet();
    _sourceCache.removeWhere((aid, _) => !nearby.contains(aid));
  }

  Future<ShortVideoSource> sourceFor(BaseRcmdVideoItemModel item) {
    final aid = item.aid;
    if (aid == null) {
      return Future.error(StateError('视频缺少 aid'));
    }
    final cached = _sourceCache[aid];
    if (cached != null) return cached;

    late final Future<ShortVideoSource> future;
    future =
        Future<ShortVideoSource>.sync(
          () => (sourceResolver ?? _resolveSource)(item),
        ).catchError((Object error, StackTrace stack) {
          if (identical(_sourceCache[aid], future)) {
            _sourceCache.remove(aid);
          }
          return Future<ShortVideoSource>.error(error, stack);
        });
    while (_sourceCache.length >= 6) {
      _sourceCache.remove(_sourceCache.keys.first);
    }
    _sourceCache[aid] = future;
    return future;
  }

  Future<ShortVideoSource> sourceForPart(BaseRcmdVideoItemModel item, int cid) {
    if (item.aid == null) {
      return Future.error(StateError('视频缺少 aid'));
    }
    return Future<ShortVideoSource>.sync(
      () => sourceResolver != null
          ? sourceResolver!(item)
          : _resolveSource(item, cidOverride: cid),
    );
  }

  void invalidateSource(BaseRcmdVideoItemModel item) {
    final aid = item.aid;
    if (aid != null) _sourceCache.remove(aid);
  }

  Future<ShortVideoSource> _resolveSource(
    BaseRcmdVideoItemModel item, {
    int? cidOverride,
  }) async {
    final aid = item.aid!;
    final bvid = item.bvid ?? IdUtils.av2bv(aid);
    var cid = cidOverride ?? item.cid;
    double? pageAspectRatio;
    var isVertical = item.uri?.isVerticalFromUri == true;

    if (cid == null) {
      final page = await SearchHttp.ab2cWithDimension(aid: aid, bvid: bvid);
      cid = page?.cid;
      isVertical = page?.dimension?.isVertical ?? isVertical;
      final width = page?.dimension?.width ?? 0;
      final height = page?.dimension?.height ?? 0;
      if (width > 0 && height > 0) pageAspectRatio = width / height;
    }
    if (cid == null) {
      throw StateError('无法获取视频分P信息');
    }

    final tryLook = !Accounts.video.isLogin && Pref.p1080;
    var voiceBalance = false;
    try {
      voiceBalance = Platform.isAndroid && Pref.audioNormalization != '0';
    } catch (_) {}
    Future<LoadingState<PlayUrlModel>> load(int quality) => VideoHttp.videoUrl(
      avid: aid,
      bvid: bvid,
      cid: cid!,
      qn: quality,
      tryLook: tryLook,
      videoType: VideoType.ugc,
      voiceBalance: voiceBalance,
    );
    final result = await load(VideoQuality.hdrVivid.code);
    if (result case Success(:final response)) {
      if (response.dash?.video?.isNotEmpty == true) {
        final missing = response.missingVideoQualityBelowHighest;
        if (missing != -1) {
          // Supplement advertised streams like the ordinary player; failure
          // must not discard already playable qualities.
          try {
            if (await load(missing).timeout(const Duration(seconds: 2))
                case Success(response: final additional)) {
              response.dash!.video!.merge(additional.dash?.video);
            }
          } catch (_) {}
        }
      }
      final isWiFi = PlatformUtils.isMobile
          ? await ConnectivityUtils.isWiFi
          : true;
      final preferred = PlaybackQuality.forNetwork(isWiFi);
      final preferCodecs = isWiFi
          ? Pref.preferCodecs
          : Pref.preferCodecsCellular;
      final preferAudioQa = isWiFi
          ? Pref.defaultAudioQa
          : Pref.defaultAudioQaCellular;
      final dash = response.dash;
      final byQuality = <int, List<VideoItem>>{};
      for (final video in dash?.video ?? const <VideoItem>[]) {
        if (video.playUrls.isNotEmpty) {
          (byQuality[video.id] ??= []).add(video);
        }
      }
      final streams = <int, (VideoItem, String)>{};
      for (final entry in byQuality.entries) {
        final candidates = entry.value;
        VideoItem chosen = candidates.first;
        final codecNames = candidates
            .map((v) => v.codecs)
            .whereType<String>()
            .where((c) => c.isNotEmpty)
            .toList();
        if (codecNames.isNotEmpty && preferCodecs.isNotEmpty) {
          final targetDecode = VideoUtils.selectCodec(codecNames, preferCodecs);
          chosen = candidates.firstWhere(
            (v) =>
                v.codecs != null &&
                targetDecode.codes.any(v.codecs!.startsWith),
            orElse: () => candidates.first,
          );
        } else {
          chosen = candidates.firstWhere(
            (v) => v.codecid == 12 || v.codecid == 7,
            orElse: () => candidates.first,
          );
        }
        final cdnUrl = VideoUtils.getCdnUrl(chosen.playUrls);
        if (cdnUrl.isNotEmpty) {
          streams[entry.key] = (chosen, cdnUrl);
        }
      }
      if (streams.isNotEmpty) {
        String? audioUrl;
        final audios = dash?.audio;
        if (audios != null && audios.isNotEmpty) {
          final targetAudio = VideoUtils.findTargetAudio(audios, preferAudioQa);
          if (targetAudio.playUrls.isNotEmpty) {
            audioUrl = VideoUtils.getCdnUrl(
              targetAudio.playUrls,
              isAudio: true,
            );
          }
        }
        final urls = streams.map((quality, stream) {
          final video = stream.$2;
          return MapEntry(
            quality,
            audioUrl == null || audioUrl.isEmpty
                ? video
                : 'edl://!no_chapters;%${video.length}%$video;'
                      '!new_stream;!no_chapters;%${audioUrl.length}%$audioUrl',
          );
        });
        final quality = streams.keys.toList().findTargetMedia(
          (id) => id,
          preferred,
        );
        final (video, _) = streams[quality]!;
        final width = video.width ?? 0;
        final height = video.height ?? 0;
        return ShortVideoSource(
          url: urls[quality]!,
          cid: cid,
          isVertical: width > 0 && height > 0 ? height > width : isVertical,
          aspectRatio: width > 0 && height > 0
              ? width / height
              : pageAspectRatio,
          quality: quality,
          qualityUrls: urls,
          volume: response.volume,
        );
      }
      if (response.durl?.firstOrNull case final durl?
          when durl.playUrls.isNotEmpty) {
        final url = VideoUtils.getCdnUrl(durl.playUrls);
        final quality = response.quality ?? preferred;
        return ShortVideoSource(
          url: url,
          cid: cid,
          isVertical: isVertical,
          aspectRatio: pageAspectRatio,
          quality: quality,
          qualityUrls: {quality: url},
          volume: response.volume,
        );
      }
      throw StateError('未获取到可用播放地址');
    }
    throw StateError(result.toString());
  }

  String _friendlyError(Object error) {
    return error.toString().replaceFirst('Bad state: ', '');
  }
}
