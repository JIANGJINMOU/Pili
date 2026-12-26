import 'dart:async';

import 'package:PiliPlus/pages/short_video/clean_screen_level.dart';
import 'package:PiliPlus/pages/short_video/progress_bar.dart';
import 'package:PiliPlus/utils/playback_wakelock.dart';
import 'package:PiliPlus/utils/playback_quality.dart';
import 'package:PiliPlus/pages/short_video/search_sheet.dart';

import 'package:PiliPlus/pages/short_video/launch.dart';
import 'package:PiliPlus/pages/short_video/system_ui.dart';

import 'package:PiliPlus/pages/short_video/comment_layout.dart';

import 'package:PiliPlus/pages/short_video/subtitles.dart';

import 'package:PiliPlus/pages/short_video/danmaku.dart';
import 'package:PiliPlus/models/common/video/base_quality.dart';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'package:PiliPlus/pages/short_video/preload_scheduler.dart';
import 'package:PiliPlus/pages/short_video/player_pool.dart';
import 'package:PiliPlus/pages/short_video/recommendation/watch_session.dart';

import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/common/image_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/pages/short_video/comment_sheet.dart';
import 'package:PiliPlus/pages/short_video/controller.dart';
import 'package:PiliPlus/pages/short_video/danmaku_input.dart';
import 'package:PiliPlus/pages/short_video/detail_sheet.dart';
import 'package:PiliPlus/pages/short_video/fav_sheet.dart';
import 'package:PiliPlus/pages/short_video/pager.dart';
import 'package:PiliPlus/pages/short_video/player.dart';
import 'package:PiliPlus/pages/setting/widgets/fixed_speed_setting.dart';
import 'package:PiliPlus/utils/fixed_playback_speed.dart';
import 'package:PiliPlus/common/widgets/flutter/popup_menu.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/pages/short_video/preferences.dart';
import 'package:PiliPlus/models/common/setting_type.dart';
import 'package:PiliPlus/pages/setting/common_setting.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/services/audio_session.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/share_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:media_kit_video/media_kit_video.dart';

class ShortVideoPage extends StatefulWidget {
  const ShortVideoPage({
    super.key,
    this.playerFactory = createShortVideoPlayer,
    this.networkAllowed,
    this.initialLaunch,
  });
  final ShortVideoPlayerFactory playerFactory;
  final Future<bool> Function()? networkAllowed;
  final ShortVideoLaunch? initialLaunch;

  @override
  State<ShortVideoPage> createState() => _ShortVideoPageState();
}

class _ShortVideoPageState extends State<ShortVideoPage>
    with WidgetsBindingObserver {
  late final ShortVideoController _controller;
  String? _controllerTag;
  final PageController _pageController = PageController(keepPage: false);
  int _currentIndex = 0;
  bool _appActive =
      WidgetsBinding.instance.lifecycleState == null ||
      (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive);
  bool _muted = false;
  late ShortVideoPreferences _preferences;
  StreamSubscription<dynamic>? _settingsSubscription;
  bool _scrolling = false;
  bool _settingsOpen = false;
  bool _advancing = false;
  bool _overlayOpen = false;
  int? _preloadIndex;
  late final ShortVideoPreloadScheduler _preloader;
  final _playerPool = ShortVideoPlayerPool();
  bool _playbackReady = false;
  Future<void>? _brightnessChange;
  bool _rebasing = false;
  Worker? _launchWorker;

  bool get _preloadAllowed =>
      _preferences.enabled &&
      _preferences.preload &&
      _playbackReady &&
      _appActive &&
      !_settingsOpen &&
      !_overlayOpen;

  bool get _mayPreload => _preloadAllowed && !_scrolling;

  void _schedulePreload({bool preserveAuthorized = false}) {
    _preloader.cancel();
    if (preserveAuthorized &&
        _preloadAllowed &&
        _preloadIndex == _currentIndex + 1) {
      return;
    }
    if (mounted && _preloadIndex != null) {
      setState(() => _preloadIndex = null);
    }
    if (_mayPreload) _preloader.schedule(_currentIndex);
  }

  Future<bool> _networkAllowed() async {
    if (widget.networkAllowed case final check?) return check();
    final networks = await Connectivity().checkConnectivity();
    return networks.contains(ConnectivityResult.wifi) ||
        networks.contains(ConnectivityResult.ethernet) ||
        (_preferences.cellularPreload &&
            networks.contains(ConnectivityResult.mobile));
  }

  void _playbackFailed(int index) {
    if (!mounted || index != _currentIndex) return;
    // Never skip the current video just because the network is unavailable.
    _preloader.cancel();
    setState(() {
      _playbackReady = false;
      _preloadIndex = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _preferences = ShortVideoPreferences.read();
    _muted = _preferences.muted;
    _preloader = ShortVideoPreloadScheduler((index) {
      if (mounted && _mayPreload && index == _currentIndex) {
        setState(() => _preloadIndex = index + 1);
      }
    }, networkAllowed: _networkAllowed);
    final args = Get.arguments;
    final launch =
        widget.initialLaunch ?? (args is ShortVideoLaunch ? args : null);
    if (launch?.creatorMid != null) {
      _controllerTag = 'creator-${identityHashCode(this)}';
    }
    _controller = Get.put(
      ShortVideoController(
        preferences: _preferences,
        initialLaunch: launch,
      ),
      tag: _controllerTag,
    );
    _launchWorker = ever(_controller.launchRevision, (_) {
      if (!mounted) return;
      _preloader.cancel();
      setState(() {
        _currentIndex = 0;
        _preloadIndex = null;
        _scrolling = _overlayOpen = false;
        _playbackReady = false;
      });
      if (_pageController.hasClients) _pageController.jumpToPage(0);
      _schedulePreload();
      WidgetsBinding.instance.addPostFrameCallback((_) => _applySystemBars());
    });
    _settingsSubscription = GStorage.setting.watch().listen((event) {
      if (!mounted || !event.key.toString().startsWith('shortVideo')) return;
      final previous = _preferences;
      setState(() {
        _preferences = ShortVideoPreferences.read();
        if (!_preferences.enabled) {
          _scrolling = false;
          _overlayOpen = false;
        }
        if (previous.muted != _preferences.muted) _muted = _preferences.muted;
      });
      _controller.preferences = _preferences;
      if (previous.showStatusBar != _preferences.showStatusBar) {
        _applySystemBars();
      }
      if (_preferences.enabled &&
          !previous.enabled &&
          _controller.items.isEmpty) {
        unawaited(_controller.refreshFeed());
      } else if ((previous.onlyVertical != _preferences.onlyVertical ||
              previous.onlyHorizontal != _preferences.onlyHorizontal) &&
          !_controller.isCreatorFeed &&
          !_controller.isSearchFeed) {
        final items = _controller.items;
        if (_currentIndex < items.length &&
            _controller.isExplicitVideo(items[_currentIndex])) {
          _controller.refillAfterExplicit(_currentIndex);
        } else {
          items.clear();
          unawaited(_refresh());
        }
      }
      _schedulePreload(
        preserveAuthorized:
            event.key != SettingBoxKey.shortVideoCellularPreload &&
            event.key != SettingBoxKey.shortVideoPreload,
      );
    });
    WidgetsBinding.instance.addObserver(this);
    if (PlatformUtils.isMobile) {
      portraitUpMode();
      WidgetsBinding.instance.addPostFrameCallback((_) => _applySystemBars());
    }
  }

  void _applySystemBars() {
    if (mounted &&
        PlatformUtils.isMobile &&
        !_settingsOpen &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(applyShortVideoSystemBars(_preferences.showStatusBar));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.inactive
        ? _appActive
        : state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) _applySystemBars();
    if (active != _appActive && mounted) {
      setState(() => _appActive = active);
      _schedulePreload();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settingsSubscription?.cancel();
    _launchWorker?.dispose();
    _preloader.dispose();
    _pageController.dispose();
    Get.delete<ShortVideoController>(tag: _controllerTag);
    if (_brightnessChange case final pending?) {
      unawaited(_resetBrightness(pending));
    }
    if (PlatformUtils.isMobile) {
      showSystemBar();
      fullMode();
    }
    super.dispose();
  }

  Future<void> _setAppBrightness(double value) => _brightnessChange =
      ScreenBrightnessPlatform.instance.setApplicationScreenBrightness(value);

  Future<void> _resetBrightness(Future<void> pending) async {
    try {
      await pending;
    } catch (_) {}
    try {
      await ScreenBrightnessPlatform.instance
          .resetApplicationScreenBrightness();
    } catch (_) {}
  }

  Future<void> _refresh() async {
    // A successful search replaces the launch. A failed one keeps the page.
    if (_controller.isSearchFeed) return _controller.refreshFeed();
    _playbackReady = false;
    _preloader.cancel();
    if (mounted) {
      setState(() {
        _currentIndex = 0;
        _preloadIndex = null;
        _scrolling = false;
      });
    }
    if (_pageController.hasClients) _pageController.jumpToPage(0);
    await _controller.refreshFeed();
    if (mounted) _schedulePreload();
  }

  Future<void> _goToNext(int index) async {
    if (_advancing ||
        _overlayOpen ||
        _scrolling ||
        _settingsOpen ||
        !_appActive ||
        !_preferences.enabled ||
        index != _currentIndex) {
      return;
    }
    _advancing = true;
    final revision = _controller.launchRevision.value;
    try {
      if (index + 1 >= _controller.items.length) await _controller.loadMore();
      if (!mounted ||
          revision != _controller.launchRevision.value ||
          _overlayOpen ||
          _scrolling ||
          _settingsOpen ||
          !_appActive ||
          !_preferences.enabled ||
          index != _currentIndex) {
        return;
      }
      if (index + 1 < _controller.items.length && _pageController.hasClients) {
        if (MediaQuery.disableAnimationsOf(context)) {
          _pageController.jumpToPage(index + 1);
        } else {
          await _pageController.animateToPage(
            index + 1,
            duration: Duration(
              milliseconds:
                  _preferences.swipeStyle == ShortVideoSwipeStyle.quick
                  ? 220
                  : 320,
            ),
            curve: Curves.easeOutCubic,
          );
        }
      } else {
        SmartDialog.showToast('暂时没有更多视频');
      }
    } finally {
      _advancing = false;
    }
  }

  void _toggleMuted() {
    if (_preferences.haptics) HapticFeedback.selectionClick();
    setState(() => _muted = !_muted);
  }

  Future<void> _openSettings() async {
    if (_settingsOpen) return;
    setState(() => _settingsOpen = true);
    _schedulePreload();
    try {
      await Get.to(
        () => const CommonSetting(settingType: SettingType.shortVideoSetting),
      );
    } finally {
      if (mounted) {
        setState(() => _settingsOpen = false);
        _schedulePreload();
        _applySystemBars();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = _preferences.showStatusBar
        ? MediaQuery.viewPaddingOf(context).top
        : 0.0;
    if (!_preferences.enabled) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: const Text('竖屏视频')),
        body: _CenteredStatus(
          icon: Icons.smart_display_outlined,
          message: '竖屏视频已关闭',
          actionText: '竖屏设置',
          onAction: _openSettings,
        ),
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemStatusBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: Obx(() {
          if (_controller.items.isEmpty) {
            final loading = _controller.isInitialLoading.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                _CenteredStatus(
                  icon: loading
                      ? Icons.smart_display_rounded
                      : Icons.cloud_off_rounded,
                  message: loading
                      ? '正在准备竖屏视频…'
                      : (_controller.errorMessage.value ?? '加载失败'),
                  loading: loading,
                  actionText: loading ? null : '重试',
                  onAction: loading ? null : _refresh,
                ),
                Positioned(
                  top: topPadding + 4,
                  left: 8,
                  child: _PortraitBackButton(onPressed: Get.back),
                ),
              ],
            );
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              ShortVideoPager(
                key: ValueKey(_controller.launchRevision.value),
                controller: _pageController,
                style: _preferences.swipeStyle,
                scrollEnabled: !_overlayOpen && !_settingsOpen,
                itemCount: _controller.items.length,
                itemKey: (index) => ValueKey(_controller.items[index].aid),
                findChildIndexCallback: (key) {
                  if (key is! ValueKey<int?>) return null;
                  final index = _controller.items.indexWhere(
                    (item) => item.aid == key.value,
                  );
                  return index < 0 ? null : index;
                },
                onScrollingChanged: (scrolling) {
                  if (mounted && scrolling != _scrolling) {
                    _scrolling = scrolling;
                    // Stop new speculative work, but do not revoke an already
                    // authorized next-player preparation halfway through open().
                    if (scrolling) _preloader.cancel();
                  }
                },
                onSettled: (index) {
                  if (!mounted ||
                      _rebasing ||
                      index >= _controller.items.length) {
                    return;
                  }
                  if (_currentIndex != index) {
                    if (_preferences.haptics) HapticFeedback.selectionClick();
                    _controller.onPageChanged(index);
                    _playbackReady = false;
                    _rebasing = true;
                    final removed = _controller.trimBefore(index);
                    setState(() {
                      _currentIndex = index - removed;
                      _preloadIndex = null;
                    });
                    if (removed > 0 && _pageController.hasClients) {
                      _pageController.jumpToPage(_currentIndex);
                    }
                    _rebasing = false;
                  }
                  _schedulePreload(preserveAuthorized: true);
                },
                itemBuilder: (context, index) {
                  final item = _controller.items[index];
                  return ShortVideoItem(
                    key: ValueKey(item.aid ?? item.bvid),
                    item: item,
                    controller: _controller,
                    playerFactory: widget.playerFactory,
                    playerPool: _playerPool,
                    current: index == _currentIndex,
                    onPlaybackError: () => _playbackFailed(index),
                    onPlaybackReady: () {
                      if (mounted && index == _currentIndex) {
                        if (!_playbackReady) {
                          _playbackReady = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && index == _currentIndex) {
                              _schedulePreload(preserveAuthorized: true);
                            }
                          });
                        }
                        // A small first batch must not strand the user on one
                        // looping video. Refill only after playback is ready.
                        if (_controller.items.length - index < 6) {
                          unawaited(_controller.loadMore());
                        }
                      }
                    },
                    active:
                        index == _currentIndex && _appActive && !_settingsOpen,
                    preload:
                        _preloadAllowed &&
                        index == _preloadIndex &&
                        index == _currentIndex + 1,
                    // Keep the session and position when focus is interrupted.
                    retain:
                        index == _currentIndex ||
                        ((index - _currentIndex).abs() <= 1 && _appActive),
                    preferences: _preferences,
                    setAppBrightness: _setAppBrightness,
                    muted: _muted,
                    onToggleMuted: _toggleMuted,
                    onRefresh: _refresh,
                    onNext: () => _goToNext(index),
                    onSettings: _openSettings,
                    onPanelChanged: (open) {
                      if (mounted && open != _overlayOpen) {
                        setState(() => _overlayOpen = open);
                        _schedulePreload();
                      }
                    },
                  );
                },
              ),
              Positioned(
                top: topPadding + 58,
                left: 0,
                right: 0,
                child: Obx(() {
                  if (_controller.isLoadingMore.value) {
                    return const Center(
                      child: _FeedStatusChip(
                        icon: Icons.downloading_rounded,
                        label: '正在加载更多',
                      ),
                    );
                  }
                  final error = _controller.loadMoreError.value;
                  if (error == null) return const SizedBox.shrink();
                  return Center(
                    child: _FeedStatusChip(
                      icon: Icons.refresh_rounded,
                      label: error,
                      onTap: _controller.loadMore,
                    ),
                  );
                }),
              ),
            ],
          );
        }),
      ),
    );
  }
}

class ShortVideoItem extends StatefulWidget {
  const ShortVideoItem({
    super.key,
    required this.item,
    required this.controller,
    required this.active,
    required this.preload,
    required this.muted,
    required this.onToggleMuted,
    required this.onRefresh,
    required this.onNext,
    this.onSettings,
    this.onPanelChanged,
    this.retain = false,
    this.playerPool,
    this.current = true,
    this.onPlaybackError,
    this.onPlaybackReady,
    this.setAppBrightness,
    this.preferences = const ShortVideoPreferences(),
    this.loadReplies = loadShortVideoReplies,
    this.playerFactory = createShortVideoPlayer,
  });

  final BaseRcmdVideoItemModel item;
  final ShortVideoController controller;
  final bool active;
  final bool preload;
  final bool muted;
  final VoidCallback onToggleMuted;
  final VoidCallback onRefresh;
  final VoidCallback onNext;
  final ShortVideoReplyLoader loadReplies;
  final VoidCallback? onSettings;
  final ValueChanged<bool>? onPanelChanged;
  final bool retain;
  final ShortVideoPlayerPool? playerPool;
  final bool current;
  final VoidCallback? onPlaybackError;
  final VoidCallback? onPlaybackReady;
  final Future<void> Function(double)? setAppBrightness;
  final ShortVideoPreferences preferences;
  final ShortVideoPlayerFactory playerFactory;

  @override
  State<ShortVideoItem> createState() => _ShortVideoItemState();
}

enum _ShortVideoPanel { none, coin }

class _ShortVideoItemState extends State<ShortVideoItem>
    with
        WidgetsBindingObserver,
        SingleTickerProviderStateMixin,
        AudioNormalizationMixin {
  Player? _player;
  // A native pause can finish after State.widget has been detached.
  late final _playerPool = widget.playerPool;
  ShortVideoWatchSession _watch = ShortVideoWatchSession();
  bool _exposed = false;
  int _profileRevision = -1;
  bool _completionHandled = false;
  bool _reportedError = false;
  bool _reportedReady = false;
  Timer? _retryTimer, _stallTimer, _errorConfirmationTimer;
  String? _pendingPlaybackError;
  Duration _healthyProgress = Duration.zero;
  bool _retrying = false;
  int _retryAttempts = 0;
  Duration _resumePosition = Duration.zero;
  int? _preferredQuality;
  Future<void>? _qualityUpdate;

  void _cancelRecoveryTimers() {
    _errorConfirmationTimer?.cancel();
    _errorConfirmationTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _stallTimer?.cancel();
    _stallTimer = null;
  }

  void _scheduleRecovery() {
    if (!mounted ||
        !_canPlay ||
        _error == null ||
        _retrying ||
        _retryTimer != null ||
        _retryAttempts >= 3) {
      return;
    }
    _retryTimer = Timer(Duration(seconds: 1 << _retryAttempts), () {
      _retryTimer = null;
      if (mounted && _canPlay && _error != null) {
        unawaited(_retry(automatic: true));
      }
    });
  }

  void _updateRecoveryTimers() {
    if (!_canPlay) {
      _cancelRecoveryTimers();
      return;
    }
    if (_pendingPlaybackError != null && _error == null && !_loading) {
      _errorConfirmationTimer ??= Timer(const Duration(seconds: 3), () {
        _errorConfirmationTimer = null;
        if (!mounted || !_canPlay || _pendingPlaybackError == null) return;
        _setState(() => _error = _pendingPlaybackError);
        _pendingPlaybackError = null;
        _reportError();
      });
    }
    if (_error != null) _scheduleRecovery();
    if (_buffering && !_loading && !_retrying && _error == null) {
      _stallTimer ??= Timer(const Duration(seconds: 30), () {
        _stallTimer = null;
        if (mounted && _canPlay && _buffering) {
          _setState(() => _error = '网络缓冲超时，请稍候或重新加载');
          _reportError();
        }
      });
    } else {
      _stallTimer?.cancel();
      _stallTimer = null;
    }
  }

  Future<void> _disposePlayer(Player player) async {
    try {
      await (_playerPool?.release(player) ?? player.dispose());
    } catch (error, stack) {
      logger.w('short-video disposal', error: error, stackTrace: stack);
    }
  }

  void _trackWatch() {
    unawaited(
      PlaybackWakelock.set(
        this,
        mounted && _canPlay && (_loading || _playing || _buffering),
      ),
    );
    if (_profileRevision != widget.controller.profileRevision) {
      _profileRevision = widget.controller.profileRevision;
      _watch = ShortVideoWatchSession();
      _exposed = false;
    }
    final watching =
        _canPlay &&
        _playing &&
        !_buffering &&
        (_videoController == null || _firstFrameReady) &&
        !_speedMenuOpen &&
        !_scrubbing &&
        !_commentsOpen &&
        _panel == _ShortVideoPanel.none;
    if (_watch.closed && watching) _watch = ShortVideoWatchSession();
    _watch.playing(
      watching && widget.preferences.personalized,
      rate: _speeding ? _longPressRate : _baseRate,
    );
    if (watching && !_watch.failed) {
      if (!_reportedReady) {
        _reportedReady = true;
        widget.onPlaybackReady?.call();
      }
      if (!_exposed) {
        _exposed = true;
        widget.controller.recordExposure(widget.item);
      }
    }
  }

  void _settleWatch({bool completed = false, bool leaving = false}) {
    final delta = _watch.settle(
      duration: _duration > Duration.zero
          ? _duration
          : Duration(seconds: widget.item.duration.clamp(0, 86400)),
      completed: completed,
      leaving: leaving,
    );
    widget.controller.recordWeight(
      widget.item,
      delta,
      revision: _profileRevision,
    );
  }

  void _feedback(ShortVideoFeedback feedback, {bool enabled = true}) {
    if (!widget.preferences.personalized) return;
    widget.controller.recordWeight(
      widget.item,
      _watch.feedback(feedback, enabled: enabled),
      revision: _profileRevision,
    );
  }

  void _reportError() {
    _healthyProgress = Duration.zero;
    _reportedReady = false;
    _scheduleRecovery();
    _watch.failed = true;
    _watch.playing(false);
    if (widget.active && !_reportedError) {
      _reportedError = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active && _error != null) {
          widget.onPlaybackError?.call();
        }
      });
    }
  }

  VideoController? _videoController;
  ShortVideoSource? _source;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier(
    Duration.zero,
  );
  Duration _duration = Duration.zero;
  bool _playing = false;
  bool _buffering = false;
  bool _loading = false;
  bool _liked = false;
  bool _likeBusy = false;
  bool _tripleBusy = false;
  bool _isCoined = false;
  int _userCoinCount = 0;
  bool _coinBusy = false;
  bool _isFavorited = false;
  bool _favoriteBusy = false;
  bool _isFollowing = false;
  bool _followBusy = false;
  bool _showDoubleTapLike = false;
  Timer? _doubleTapLikeTimer;
  late bool _cleanScreen = widget.preferences.cleanScreen;
  late bool _subtitlesEnabled = widget.preferences.subtitlesEnabled;

  bool _qualityBusy = false;
  bool _scrubbing = false;
  final _seekPreview = ValueNotifier<Duration?>(null);
  final ValueNotifier<ShortVideoLocalDanmaku?> _localDanmaku = ValueNotifier(
    null,
  );
  int _localDanmakuSeq = 0;
  double _seekMs = 0;
  double? _dragVolume;
  late bool _danmakuEnabled = widget.preferences.danmakuEnabled;
  int? _selectedQuality;
  bool _speeding = false;
  bool _speedLocked = false;
  bool _speedLockArmed = false;
  double _longPressStartY = 0;
  bool _speedMenuOpen = false;
  double _temporaryRate = 1;
  double get _baseRate => widget.preferences.fixedSpeed.enabled
      ? widget.preferences.fixedSpeed.rate
      : _temporaryRate;
  double get _longPressRate {
    try {
      if (Pref.enableAutoLongPressSpeed) {
        return (_baseRate * 2).clamp(2.0, 5.0);
      }
      final configured = Pref.longPressSpeedDefault;
      if (configured > _baseRate) return configured;
    } catch (_) {}
    return _baseRate < 2 ? 2 : _baseRate;
  }

  bool get _speedLockEnabled {
    try {
      return Pref.enableLongPressSpeedLock;
    } catch (_) {
      return true;
    }
  }

  String? _error;
  int _generation = 0;
  Future<void>? _prepareFuture;
  bool _metadataLoaded = false;
  VideoDetailData? _detail;
  String? _currentPartTitle;
  int? _partCid;
  (int, Duration)? _returnPosition;
  int _lastHeartbeatSec = -1;
  DateTime _lastHeartbeatAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _heartbeatCompleted = false;
  bool _audioInterrupted = false;
  int _viewCount = 0;
  int _likeCount = 0;
  int _coinCount = 0;
  int _replyCount = 0;
  int _favoriteCount = 0;
  int _shareCount = 0;
  int? _authorMid;
  String? _authorName;
  String? _authorFace;
  _ShortVideoPanel _panel = _ShortVideoPanel.none;
  bool _commentsOpen = false;
  late final AnimationController _commentAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 220),
  );
  final ValueNotifier<double> _commentExtent = ValueNotifier(.5);
  bool _firstFrameReady = false;
  bool _userPaused = false;
  bool _routeCovered = false;
  int _playbackRevision = 0;
  bool _foreground =
      WidgetsBinding.instance.lifecycleState == null ||
      (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive);
  bool get _canPlay =>
      widget.active &&
      _foreground &&
      !_userPaused &&
      !_routeCovered &&
      !_qualityBusy;

  String get _bvid => widget.item.bvid ?? IdUtils.av2bv(widget.item.aid!);

  @override
  void initState() {
    super.initState();
    _viewCount = widget.item.stat.view ?? 0;
    _likeCount = widget.item.stat.like ?? 0;
    _replyCount = 0;
    _authorMid = widget.item.owner.mid;
    _authorName = widget.item.owner.name;
    _isFollowing = widget.item.isFollowed;
    _resumePosition = widget.controller.takeInitialPosition(widget.item);
    _userPaused = !widget.preferences.autoPlay;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_syncPlayback());
  }

  @override
  void didUpdateWidget(covariant ShortVideoItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) {
      _reportedReady = false;
      _dragVolume = null;
    }
    if (oldWidget.preferences.personalized != widget.preferences.personalized) {
      _watch = ShortVideoWatchSession();
    }
    if (oldWidget.preferences.danmakuEnabled !=
        widget.preferences.danmakuEnabled) {
      _danmakuEnabled = widget.preferences.danmakuEnabled;
    }
    if (oldWidget.preferences.subtitlesEnabled !=
        widget.preferences.subtitlesEnabled) {
      _subtitlesEnabled = widget.preferences.subtitlesEnabled;
    }
    if (oldWidget.preferences.cleanScreen != widget.preferences.cleanScreen) {
      _cleanScreen = widget.preferences.cleanScreen;
    }
    if (!widget.active && _seekPreview.value != null) {
      unawaited(_endGestureSeek(commit: false));
    }
    _trackWatch();
    if (oldWidget.current && !widget.current) {
      _reportHistory(force: true);
      _settleWatch(leaving: true);
    } else if (oldWidget.active && !widget.active) {
      _reportHistory(force: true);
      _settleWatch();
    }
    if (widget.active && _error != null) _reportError();
    if (oldWidget.preferences.fixedSpeed.enabled &&
        !widget.preferences.fixedSpeed.enabled) {
      _temporaryRate = 1;
    }
    if (oldWidget.preferences.autoPlay != widget.preferences.autoPlay) {
      _userPaused = !widget.preferences.autoPlay;
    }
    if (oldWidget.active != widget.active ||
        oldWidget.preload != widget.preload ||
        oldWidget.retain != widget.retain ||
        oldWidget.muted != widget.muted ||
        oldWidget.preferences.autoPlay != widget.preferences.autoPlay ||
        oldWidget.preferences.playbackRate != widget.preferences.playbackRate ||
        oldWidget.preferences.fixedSpeed.enabled !=
            widget.preferences.fixedSpeed.enabled) {
      unawaited(_syncPlayback(refreshQuality: !oldWidget.active));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.inactive
        ? _foreground
        : state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.inactive && _speeding) {
      _setState(() {
        _speeding = false;
        _speedLocked = false;
        _speedLockArmed = false;
      });
      unawaited(_syncPlayback());
    }
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground && _seekPreview.value != null) {
      unawaited(_endGestureSeek(commit: false));
    }
    if (!foreground) {
      _reportHistory(force: true);
      _settleWatch();
    }
    // Pause immediately: in paused/hidden state Flutter may not build a frame,
    // so waiting for the parent's next rebuild could leave audio running.
    unawaited(_syncPlayback(refreshQuality: foreground));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reportHistory(force: true);
    AudioSessionHandler.unregisterExternalClient(this);
    _audioInterrupted = false;
    _doubleTapLikeTimer?.cancel();
    _cancelRecoveryTimers();
    unawaited(PlaybackWakelock.set(this, false));
    _generation++;
    _playbackRevision++;
    _disposeSubscriptions();
    _watch.playing(false);
    _settleWatch();
    if (_player case final player?) unawaited(_disposePlayer(player));
    _commentAnimation.dispose();
    _commentExtent.dispose();
    _positionNotifier.dispose();
    _seekPreview.dispose();
    _localDanmaku.dispose();
    super.dispose();
  }

  Map<String, String>? _mediaExtras(ShortVideoSource? source) {
    Map<String, String>? extras;
    try {
      extras = Map<String, String>.from(Pref.initBuffer(_baseRate));
    } catch (_) {
      extras = null;
    }
    try {
      return audioFilterExtras(source?.volume, map: extras);
    } catch (_) {
      return extras;
    }
  }

  Future<void> _applyPlayerVolume(Player player, double target) {
    if (player.runtimeType == NativePlayer) {
      return setVolumeCapped(player, target) ?? Future.value();
    }
    return player.setVolume(target * 100);
  }

  void _onAudioInterruptedPause() {
    if (!mounted || !_canPlay) return;
    _audioInterrupted = true;
    _userPaused = true;
    unawaited(_syncPlayback());
  }

  void _onAudioInterruptedPlay() {
    if (!mounted || !_audioInterrupted) return;
    _audioInterrupted = false;
    if (_userPaused) {
      _userPaused = false;
      unawaited(_syncPlayback());
    }
  }

  void _reportHistory({bool completed = false, bool force = false}) {
    final source = _source;
    if (source == null) return;
    try {
      if (!Accounts.heartbeat.isLogin || Pref.historyPause) return;
    } catch (_) {
      return;
    }
    if (completed) {
      if (_heartbeatCompleted) return;
      _heartbeatCompleted = true;
      _lastHeartbeatAt = DateTime.now();
      unawaited(
        VideoHttp.heartBeat(
          aid: widget.item.aid,
          bvid: _bvid,
          cid: source.cid,
          progress: -1,
          videoType: VideoType.ugc,
        ).catchError((Object _) {}),
      );
      return;
    }
    final sec = _positionNotifier.value.inSeconds;
    if (sec <= 0) return;
    final now = DateTime.now();
    if (sec == _lastHeartbeatSec ||
        (!force &&
            now.difference(_lastHeartbeatAt) < const Duration(seconds: 15))) {
      return;
    }
    _heartbeatCompleted = false;
    _lastHeartbeatSec = sec;
    _lastHeartbeatAt = now;
    unawaited(
      VideoHttp.heartBeat(
        aid: widget.item.aid,
        bvid: _bvid,
        cid: source.cid,
        progress: sec,
        videoType: VideoType.ugc,
      ).catchError((Object _) {}),
    );
  }

  Future<void> _syncPlayback({bool refreshQuality = false}) async {
    _updateRecoveryTimers();
    _trackWatch();
    final revision = ++_playbackRevision;
    try {
      if (!widget.active && !widget.preload && !widget.retain) {
        await _releasePlayer();
        return;
      }
      final fresh = _player == null;
      if (_foreground && (widget.active || widget.preload)) {
        await _ensurePrepared();
        // open(play: false) already prepared this neighbour at zero volume.
        if (mounted && fresh && widget.preload && !widget.active) return;
      }
      if (!mounted || revision != _playbackRevision) return;
      if (_qualityUpdate case final pending?) {
        await pending;
      } else if (!fresh && refreshQuality && widget.active && _foreground) {
        await _ensurePreferredQuality();
      }
      if (!mounted || revision != _playbackRevision) return;
      final player = _player;
      if (player == null) return;
      final play = _canPlay;
      if (!play && (_speeding || _speedLocked || _speedLockArmed)) {
        _setState(() {
          _speeding = false;
          _speedLocked = false;
          _speedLockArmed = false;
        });
      }
      await _applyPlayerVolume(player, play && !widget.muted ? _volume : 0);
      if (!mounted || revision != _playbackRevision || player != _player) {
        return;
      }
      await player.setRate(
        _speeding ? _longPressRate : _baseRate,
      );
      if (!mounted || revision != _playbackRevision || player != _player) {
        return;
      }
      if (play) {
        _audioInterrupted = false;
        AudioSessionHandler.registerExternalClient(
          owner: this,
          isPlaying: () => mounted && _playing && _canPlay,
          onPause: _onAudioInterruptedPause,
          onPlay: _onAudioInterruptedPlay,
        );
        unawaited(
          audioSessionHandler?.setActive(true).catchError((Object _) => false),
        );
        await player.play();
      } else {
        if (!_audioInterrupted) {
          AudioSessionHandler.unregisterExternalClient(this);
        }
        _reportHistory(force: true);
        await player.pause();
      }
      if (mounted && widget.active && _foreground && player == _player) {
        _loadMetadataOnce();
      }
    } catch (error) {
      if (mounted && revision == _playbackRevision) {
        _setState(() {
          _loading = false;
          _error = '播放失败，请重试';
        });
        _reportError();
      }
    }
  }

  Future<void> _ensurePrepared() async {
    if (_error != null && !_retrying) return;
    // Wait for open() even when a controller is already attached. Calling play
    // on a half-initialized preloaded player caused intermittent blank frames.
    if (_prepareFuture case final pending?) return pending;
    if (_player != null) return;
    late final Future<void> future;
    future = _preparePlayer().whenComplete(() {
      if (identical(_prepareFuture, future)) _prepareFuture = null;
    });
    _prepareFuture = future;
    await future;
  }

  Future<void> _preparePlayer() async {
    final generation = ++_generation;
    Player? ownedPlayer;
    var attached = false;
    _setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final source =
          await (_partCid == null
                  ? widget.controller.sourceFor(widget.item)
                  : widget.controller.sourceForPart(widget.item, _partCid!))
              .timeout(const Duration(seconds: 20));
      if (!_mayPrepare(generation)) return;
      if (_partCid == null &&
          !widget.preferences.acceptOrientation(source.isVertical) &&
          !widget.controller.isCreatorFeed &&
          !widget.controller.isSearchFeed &&
          !widget.controller.isExplicitVideo(widget.item)) {
        throw StateError(
          widget.preferences.onlyHorizontal ? '该视频不是横屏视频' : '该视频不是竖向视频',
        );
      }
      final handle = _playerPool == null
          ? await widget.playerFactory()
          : await _playerPool.acquire(
              widget.playerFactory,
              () => _mayPrepare(generation),
            );
      if (handle == null) return;
      final player = handle.player;
      ownedPlayer = player;
      if (!_mayPrepare(generation)) {
        await _disposePlayer(player);
        return;
      }
      _watch = ShortVideoWatchSession();
      _reportedError = false;
      final videoController = handle.video;
      player.setMediaHeader(
        userAgent: BrowserUa.pc,
        referer: HttpString.baseUrl,
      );
      _player = player;
      attached = true;
      _videoController = videoController;
      _source = source;
      final preferred = await PlaybackQuality.preferred;
      if (!_shouldKeepPlayer(generation)) return;
      _preferredQuality = preferred;
      _selectedQuality = source.qualityFor(preferred);
      _listenTo(player);
      _setState(() => _firstFrameReady = false);
      if (videoController != null) {
        unawaited(
          videoController.waitUntilFirstFrameRendered
              .then<void>((_) {
                if (_shouldKeepPlayer(generation) &&
                    identical(_player, player)) {
                  _setState(() => _firstFrameReady = true);
                }
              })
              .catchError((Object _) {}),
        );
      }
      await _applyPlayerVolume(player, 0);
      if (!_shouldKeepPlayer(generation) || player != _player) return;
      await player
          .open(
            Media(
              source.qualityUrls[_selectedQuality] ?? source.url,
              start: _resumePosition > Duration.zero ? _resumePosition : null,
              extras: _mediaExtras(source),
            ),
            play: false,
          )
          .timeout(const Duration(seconds: 20));
      if (!_shouldKeepPlayer(generation)) return;
      if (_resumePosition > Duration.zero) {
        _positionNotifier.value = _resumePosition;
        _resumePosition = Duration.zero;
      }
      _setState(() => _loading = false);
      _updateRecoveryTimers();
    } catch (error) {
      if (!mounted || generation != _generation) {
        if (!attached && ownedPlayer != null) await _disposePlayer(ownedPlayer);
        return;
      }
      _disposeSubscriptions();
      final speculative = !widget.active;
      _player = null;
      _videoController = null;
      _source = null;
      _pendingPlaybackError = null;
      if (speculative) widget.controller.invalidateSource(widget.item);
      if (ownedPlayer != null) unawaited(_disposePlayer(ownedPlayer));
      _setState(() {
        _buffering = false;
        if (!speculative) {
          _error = error.toString().replaceFirst('Bad state: ', '');
        }
      });
      if (!speculative) _reportError();
    } finally {
      if (mounted && generation == _generation && _loading) {
        _setState(() => _loading = false);
      }
    }
  }

  bool _mayPrepare(int generation) =>
      mounted &&
      _foreground &&
      (widget.active || widget.preload) &&
      generation == _generation;

  bool _shouldKeepPlayer(int generation) =>
      mounted &&
      (widget.active || widget.preload || widget.retain) &&
      generation == _generation;

  void _loadMetadataOnce() {
    if (_metadataLoaded) return;
    _metadataLoaded = true;
    unawaited(
      _loadMetadata().catchError((Object error, StackTrace stack) {
        _metadataLoaded = false;
        logger.w('short-video metadata', error: error, stackTrace: stack);
      }),
    );
  }

  void _listenTo(Player player) {
    _disposeSubscriptions();
    _subscriptions.addAll([
      player.stream.playing.listen(
        (value) {
          if (!mounted || !identical(player, _player)) return;
          if (value != _playing) _setState(() => _playing = value);
        },
      ),
      player.stream.buffering.listen(
        (value) {
          if (!mounted || !identical(player, _player)) return;
          if (value == _buffering) return;
          _setState(() => _buffering = value);
          _updateRecoveryTimers();
        },
      ),
      player.stream.position.listen(
        (value) {
          if (!mounted || !identical(player, _player)) return;
          final delta = value - _positionNotifier.value;
          _positionNotifier.value = value;
          // Native error/buffering events can describe a recovered CDN request.
          // Actual forward playback wins; seeks do not reset the retry budget.
          if (_canPlay && !_loading && !_qualityBusy && delta > Duration.zero) {
            if (_buffering || _pendingPlaybackError != null || _error != null) {
              _pendingPlaybackError = null;
              _cancelRecoveryTimers();
              _setState(() {
                _buffering = false;
                _error = null;
                _watch.failed = false;
                _reportedError = false;
              });
            }
            if (_retryAttempts > 0 && delta <= const Duration(seconds: 2)) {
              _healthyProgress += delta;
              if (_healthyProgress >= const Duration(seconds: 5)) {
                _retryAttempts = 0;
              }
            }
            _reportHistory();
          }
        },
      ),
      player.stream.duration.listen(
        (value) {
          if (!mounted || !identical(player, _player)) return;
          if (value != _duration) _setState(() => _duration = value);
        },
      ),
      player.stream.completed.listen((completed) {
        if (!mounted || !identical(player, _player)) return;
        _trackWatch();
        if (!completed) _completionHandled = false;
        if (completed && _canPlay && !_scrubbing && !_completionHandled) {
          _completionHandled = true;
          _reportHistory(completed: true);
          // Seeking to the end isn't a completion signal for recommendations.
          if (!_qualityBusy &&
              !_commentsOpen &&
              !_speedMenuOpen &&
              _panel == _ShortVideoPanel.none &&
              _duration > Duration.zero &&
              _watch.watchedMs > 0 &&
              _watch.mediaMs >= _duration.inMilliseconds * 0.8) {
            _settleWatch(completed: true);
          }
          if (widget.preferences.autoNext &&
              !_qualityBusy &&
              !_speedMenuOpen &&
              !_commentsOpen &&
              _panel == _ShortVideoPanel.none) {
            widget.onNext();
          } else {
            unawaited(
              player.seek(Duration.zero).then((_) {
                if (mounted && identical(player, _player) && _canPlay) {
                  return player.play();
                }
              }),
            );
          }
        }
      }),
      player.stream.error.listen((error) {
        if (!mounted || !identical(player, _player)) return;
        if (error.isNotEmpty && !_qualityBusy) {
          _pendingPlaybackError = error;
          _updateRecoveryTimers();
        }
      }),
    ]);
  }

  Future<void> _releasePlayer() async {
    _reportHistory(force: true);
    AudioSessionHandler.unregisterExternalClient(this);
    _audioInterrupted = false;
    _cancelRecoveryTimers();
    _pendingPlaybackError = null;
    _healthyProgress = Duration.zero;
    _generation++;
    _prepareFuture = null;
    _disposeSubscriptions();
    final player = _player;
    _player = null;
    _videoController = null;
    _source = null;
    _lastHeartbeatSec = -1;
    _heartbeatCompleted = false;
    _positionNotifier.value = Duration.zero;
    _setState(() {
      _playing = false;
      _buffering = false;
      _loading = false;
      _duration = Duration.zero;
      _speeding = false;
      _speedLocked = false;
      _speedLockArmed = false;
      _firstFrameReady = false;
    });
    if (player != null) {
      try {
        await player.pause();
      } finally {
        await _disposePlayer(player);
      }
    }
  }

  Future<void> _retry({bool automatic = false}) async {
    if (_retrying ||
        !mounted ||
        !widget.active ||
        !_foreground ||
        _routeCovered) {
      return;
    }
    _retrying = true;
    _cancelRecoveryTimers();
    if (automatic) {
      _retryAttempts++;
    } else {
      _retryAttempts = 0;
    }
    final position = _positionNotifier.value;
    if (position > Duration.zero) _resumePosition = position;
    _watch = ShortVideoWatchSession();
    _reportedError = false;
    _exposed = false;
    widget.controller.invalidateSource(widget.item);
    try {
      await _releasePlayer();
      if (mounted && widget.active && _foreground && !_routeCovered) {
        await _syncPlayback();
      }
    } finally {
      _retrying = false;
      if (mounted) _updateRecoveryTimers();
    }
  }

  void _disposeSubscriptions() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
  }

  void _setState(VoidCallback fn) {
    if (mounted) {
      setState(fn);
      _trackWatch();
    }
  }

  Future<void> _togglePlayback() async {
    final player = _player;
    if (player == null || !widget.active) return;
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    _audioInterrupted = false;
    _userPaused = !_userPaused;
    await _syncPlayback();
  }

  void _triggerDoubleTapLikeEffect() {
    _doubleTapLikeTimer?.cancel();
    _setState(() => _showDoubleTapLike = true);
    _doubleTapLikeTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted) _setState(() => _showDoubleTapLike = false);
    });
  }

  void _handleDoubleTap() {
    switch (widget.preferences.doubleTapAction) {
      case ShortVideoDoubleTapAction.cleanScreen:
        _toggleCleanScreen();
      case ShortVideoDoubleTapAction.like:
        if (widget.preferences.haptics) HapticFeedback.lightImpact();
        _triggerDoubleTapLikeEffect();
        if (!_liked) unawaited(_toggleLike());
      case ShortVideoDoubleTapAction.playPause:
        unawaited(_togglePlayback());
    }
  }

  void _toggleCleanScreen() {
    if (_cleanScreen) {
      unawaited(_exitCleanScreen());
      return;
    }
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    _setState(() => _cleanScreen = true);
  }

  Future<void> _exitCleanScreen() async {
    if (!_cleanScreen) return;
    if (_seekPreview.value != null) await _endGestureSeek(commit: false);
    if (!mounted) return;
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    _setState(() => _cleanScreen = false);
    // Exiting the persistent mode must also apply to the next video/re-entry.
    try {
      await GStorage.setting.put(SettingBoxKey.shortVideoCleanScreen, false);
    } catch (_) {
      SmartDialog.showToast('已退出清屏，但默认设置保存失败');
    }
  }

  Future<void> _startFastPlayback(LongPressStartDetails details) async {
    final player = _player;
    if (player == null || !_playing || !_canPlay) return;
    _longPressStartY = details.globalPosition.dy;
    _speedLockArmed = false;
    if (_speedLocked) return;
    if (widget.preferences.haptics) HapticFeedback.mediumImpact();
    _setState(() => _speeding = true);
    await _syncPlayback();
  }

  void _updateFastPlayback(LongPressMoveUpdateDetails details) {
    if (!_speeding || _speedLocked || !_speedLockEnabled) return;
    final dy = details.globalPosition.dy - _longPressStartY;
    const threshold = 56.0;
    const hysteresis = 10.0;
    if (!_speedLockArmed && dy <= -threshold) {
      if (widget.preferences.haptics) HapticFeedback.lightImpact();
      _setState(() => _speedLockArmed = true);
    } else if (_speedLockArmed && dy >= -(threshold - hysteresis)) {
      if (widget.preferences.haptics) HapticFeedback.lightImpact();
      _setState(() => _speedLockArmed = false);
    }
  }

  Future<void> _endFastPlayback({bool cancelled = false}) async {
    final player = _player;
    if (player == null) return;
    if (!cancelled && _speedLockArmed && !_speedLocked && _speedLockEnabled) {
      if (widget.preferences.haptics) HapticFeedback.mediumImpact();
      _setState(() {
        _speedLockArmed = false;
        _speedLocked = true;
      });
      return;
    }
    if (_speedLockArmed) _setState(() => _speedLockArmed = false);
    if (_speedLocked || !_speeding) return;
    _setState(() => _speeding = false);
    await _syncPlayback();
  }

  Future<void> _unlockFastPlayback() async {
    if (!_speeding && !_speedLocked) return;
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    _setState(() {
      _speeding = false;
      _speedLocked = false;
      _speedLockArmed = false;
    });
    await _syncPlayback();
  }

  Future<void> _selectSpeed(double rate) async {
    if (FixedPlaybackSpeed.read().enabled) {
      await GStorage.setting.put(FixedPlaybackSpeed.rateKey, rate);
    } else {
      _setState(() => _temporaryRate = rate);
      await _syncPlayback();
    }
  }

  Future<void> _openSpeedMenu(BuildContext buttonContext) async {
    if (_speedMenuOpen) return;
    _speedMenuOpen = true;
    _trackWatch();
    _settleWatch();
    widget.onPanelChanged?.call(true);
    try {
      await showStaticPositionMenu<double>(
        context: buttonContext,
        initialValue: _baseRate,
        color: Colors.black.withValues(alpha: 0.8),
        menuPadding: EdgeInsets.zero,
        menuItemOuterPadding: EdgeInsets.zero,
        menuItemStateLayerColor: Colors.white,
        constraints: const BoxConstraints(minWidth: 176, maxWidth: 220),
        requestFocus: false,
        items: playbackSpeedMenuItems(
          portrait: true,
          currentRate: _baseRate,
          rates: Pref.speedList,
          onSelected: _selectSpeed,
        ),
      );
    } finally {
      _speedMenuOpen = false;
      if (mounted) {
        _trackWatch();
        widget.onPanelChanged?.call(false);
      }
    }
  }

  Future<void> _openFeedMenu(BuildContext buttonContext) async {
    if (_speedMenuOpen) return;
    _speedMenuOpen = true;
    _trackWatch();
    _settleWatch();
    widget.onPanelChanged?.call(true);
    String? action;
    try {
      action = await showStaticPositionMenu<String>(
        context: buttonContext,
        color: Colors.black.withValues(alpha: 0.9),
        items: [
          if (!widget.controller.isCreatorFeed &&
              !widget.controller.isSearchFeed)
            const PopupMenuItem(
              value: 'dislike',
              child: Text('不感兴趣', style: TextStyle(color: Colors.white)),
            ),
          if (widget.controller.isSearchFeed)
            const PopupMenuItem(
              value: 'exitSearch',
              child: Text('返回推荐', style: TextStyle(color: Colors.white)),
            ),
          const PopupMenuItem(
            value: 'watchLater',
            child: Text('稍后再看', style: TextStyle(color: Colors.white)),
          ),
          const PopupMenuItem(
            value: 'sendDanmaku',
            child: Text('发送弹幕', style: TextStyle(color: Colors.white)),
          ),
          const PopupMenuItem(
            value: 'clean',
            child: Text('清屏播放', style: TextStyle(color: Colors.white)),
          ),
          const PopupMenuItem(
            value: 'copyLink',
            child: Text('复制链接', style: TextStyle(color: Colors.white)),
          ),
          PopupMenuItem(
            value: 'refresh',
            child: Text(
              widget.controller.isSearchFeed
                  ? '刷新搜索结果'
                  : widget.controller.isCreatorFeed
                  ? '刷新UP视频'
                  : '刷新推荐',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      );
    } finally {
      _speedMenuOpen = false;
      if (mounted) {
        _trackWatch();
        widget.onPanelChanged?.call(false);
      }
    }
    if (!mounted) return;
    if (action == 'dislike') {
      widget.controller.dislike(widget.item);
      widget.onNext();
    } else if (action == 'exitSearch') {
      unawaited(widget.controller.exitSearch());
    } else if (action == 'watchLater') {
      if (_ensureLogin()) {
        unawaited(UserHttp.toViewLater(bvid: _bvid));
      }
    } else if (action == 'sendDanmaku') {
      unawaited(_openDanmakuInput());
    } else if (action == 'clean') {
      _toggleCleanScreen();
    } else if (action == 'copyLink') {
      Utils.copyText('https://www.bilibili.com/video/$_bvid');
    } else if (action == 'refresh') {
      widget.onRefresh();
    }
  }

  Future<void> _seekTo(double fraction) async {
    final player = _player;
    if (player == null || _duration <= Duration.zero) return;
    final safeFraction = fraction.clamp(0.0, 1.0);
    await player.seek(
      Duration(milliseconds: (_duration.inMilliseconds * safeFraction).round()),
    );
  }

  void _setScrubbing(bool dragging) {
    _scrubbing = dragging;
    _trackWatch();
  }

  void _startGestureSeek() {
    _seekMs = _positionNotifier.value.inMilliseconds.toDouble();
    _seekPreview.value = _positionNotifier.value;
    _setScrubbing(true);
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
  }

  void _updateGestureSeek(double dx, double width) {
    if (_seekPreview.value == null) return;
    final total = _duration.inMilliseconds;
    final scale = Pref.slideSeekRangeMs(total);
    _seekMs = (_seekMs + scale * dx / width).clamp(0.0, total.toDouble());
    _seekPreview.value = Duration(milliseconds: _seekMs.round());
  }

  Future<void> _endGestureSeek({bool commit = true}) async {
    final preview = _seekPreview.value;
    _seekPreview.value = null;
    if (preview == null) return;
    try {
      if (commit &&
          widget.active &&
          _foreground &&
          !_loading &&
          !_qualityBusy &&
          _duration > Duration.zero) {
        await _seekTo(preview.inMilliseconds / _duration.inMilliseconds)
            .timeout(const Duration(seconds: 8));
      }
    } catch (_) {
      if (mounted) SmartDialog.showToast('进度跳转失败，请重试');
    } finally {
      if (mounted && _seekPreview.value == null) _setScrubbing(false);
    }
  }

  bool get _appVolume => !PlatformUtils.isMobile || Pref.enableAppVolume;
  double get _volume => _appVolume
      ? (_dragVolume ??
            (PlatformUtils.isMobile ? Pref.appVolume : Pref.desktopVolume))
      : 1;

  Future<void> _setGestureVolume(double level) async {
    if (!widget.active || !_foreground) return;
    if (_appVolume) {
      _dragVolume = level;
      if (_player case final player?) {
        await _applyPlayerVolume(player, widget.muted ? 0 : level);
      }
    } else {
      await FlutterVolumeController.updateShowSystemUI(false);
      await FlutterVolumeController.setVolume(level);
    }
  }

  Widget _playbackGestures() => LayoutBuilder(
    builder: (context, size) {
      final interactive =
          widget.active &&
          _foreground &&
          !_routeCovered &&
          !_commentsOpen &&
          _panel == _ShortVideoPanel.none;
      final canSeek =
          interactive &&
          _player != null &&
          !_loading &&
          !_qualityBusy &&
          _duration > Duration.zero;
      final brightness = ScreenBrightnessPlatform.instance;
      final systemBrightness =
          Pref.setSystemBrightness || PlatformUtils.isDarwin;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _togglePlayback,
        onDoubleTap: _handleDoubleTap,
        onLongPressStart: _startFastPlayback,
        onLongPressMoveUpdate: _updateFastPlayback,
        onLongPressEnd: (_) => _endFastPlayback(),
        onLongPressCancel: () => _endFastPlayback(cancelled: true),
        onHorizontalDragStart: canSeek ? (_) => _startGestureSeek() : null,
        onHorizontalDragUpdate: canSeek
            ? (event) => _updateGestureSeek(event.primaryDelta!, size.maxWidth)
            : null,
        onHorizontalDragEnd: canSeek ? (_) => _endGestureSeek() : null,
        onHorizontalDragCancel: canSeek
            ? () => _endGestureSeek(commit: false)
            : null,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerCancel: (_) => _endGestureSeek(commit: false),
          child: interactive && _cleanScreen && Pref.enableSlideVolumeBrightness
              ? Row(
                  children: [
                    if (PlatformUtils.isMobile)
                      Expanded(
                        child: ShortVideoLevelDrag(
                          icon: Icons.brightness_medium,
                          travel: size.maxHeight * 3,
                          read: () => systemBrightness
                              ? brightness.system
                              : brightness.application,
                          write: systemBrightness
                              ? brightness.setSystemScreenBrightness
                              : (widget.setAppBrightness ??
                                    brightness.setApplicationScreenBrightness),
                        ),
                      )
                    else
                      const Spacer(),
                    const Spacer(),
                    Expanded(
                      child: ShortVideoLevelDrag(
                        icon: Icons.volume_up_rounded,
                        travel: size.maxHeight * .5,
                        read: () async => _appVolume
                            ? _volume
                            : await FlutterVolumeController.getVolume() ?? 1,
                        write: _setGestureVolume,
                        onEnd: _appVolume
                            ? (level) {
                                if (PlatformUtils.isMobile) {
                                  Pref.appVolume = level;
                                } else {
                                  unawaited(
                                    GStorage.setting.put(
                                      SettingBoxKey.desktopVolume,
                                      level,
                                    ),
                                  );
                                }
                              }
                            : null,
                      ),
                    ),
                  ],
                )
              : const SizedBox.expand(),
        ),
      );
    },
  );

  Future<void> _loadMetadata() async {
    final introFuture = VideoHttp.videoIntro(bvid: _bvid);
    final relationFuture = Accounts.main.isLogin
        ? VideoHttp.videoRelation(bvid: _bvid)
        : null;
    final introResult = await introFuture;
    if (!mounted) return;
    if (introResult case Success(:final response)) {
      final stat = response.stat;
      _setState(() {
        _detail = response;
        _authorMid = response.owner?.mid ?? _authorMid;
        _authorName = response.owner?.name ?? _authorName;
        _authorFace = response.owner?.face ?? _authorFace;
        _viewCount = stat?.view ?? _viewCount;
        _likeCount = stat?.like ?? _likeCount;
        _coinCount = stat?.coin.toInt() ?? _coinCount;
        _replyCount = stat?.reply ?? _replyCount;
        _favoriteCount = stat?.favorite ?? _favoriteCount;
        _shareCount = stat?.share ?? _shareCount;
      });
    }
    if (relationFuture == null) return;
    final relationResult = await relationFuture;
    if (!mounted) return;
    if (relationResult case Success(:final response)) {
      _setState(() {
        _liked = response.like ?? _liked;
        _userCoinCount = response.coin?.toInt() ?? _userCoinCount;
        _isCoined = _userCoinCount > 0;
        _isFavorited = response.favorite ?? _isFavorited;
        _isFollowing = response.attention ?? _isFollowing;
      });
    }
  }

  bool _ensureLogin() {
    if (Get.find<AccountService>().isLogin.value) return true;
    SmartDialog.showToast('账号未登录');
    return false;
  }

  Future<void> _toggleLike() async {
    if (_likeBusy) return;
    if (widget.preferences.haptics) HapticFeedback.lightImpact();
    if (!_ensureLogin()) return;
    final previous = _liked;
    final newValue = !_liked;
    _setState(() {
      _likeBusy = true;
      _liked = newValue;
      _likeCount = (_likeCount + (newValue ? 1 : -1)).clamp(0, 1 << 31);
    });
    final result = await VideoHttp.likeVideo(bvid: _bvid, type: newValue);
    if (!mounted) return;
    if (result case Success()) {
      _feedback(ShortVideoFeedback.like, enabled: newValue);
      _setState(() => _likeBusy = false);
    } else {
      _setState(() {
        _likeBusy = false;
        _liked = previous;
        _likeCount = (_likeCount + (previous ? 1 : -1)).clamp(0, 1 << 31);
      });
      SmartDialog.showToast(result.toString());
    }
  }

  Future<void> _triggerTriple() async {
    if (_tripleBusy || _likeBusy || _coinBusy || _favoriteBusy) return;
    if (!_ensureLogin()) return;
    if (widget.preferences.haptics) HapticFeedback.heavyImpact();
    _setState(() => _tripleBusy = true);
    final result = await VideoHttp.ugcTriple(bvid: _bvid);
    if (!mounted) return;
    if (result case Success(:final response)) {
      final likedNow = response.like == true;
      final coinedNow = response.coin == true;
      final favedNow = response.fav == true;
      final addedCoins = (response.multiply ?? (coinedNow ? 2 : 0)).clamp(0, 2);
      _setState(() {
        _tripleBusy = false;
        if (likedNow && !_liked) {
          _liked = true;
          _likeCount++;
        }
        if (coinedNow) {
          _isCoined = true;
          if (addedCoins > 0) {
            _userCoinCount = (_userCoinCount + addedCoins).clamp(0, 2);
            _coinCount += addedCoins;
          }
        }
        if (favedNow && !_isFavorited) {
          _isFavorited = true;
          _favoriteCount++;
        }
      });
      if (likedNow) _feedback(ShortVideoFeedback.like);
      if (coinedNow) _feedback(ShortVideoFeedback.coin);
      if (favedNow) _feedback(ShortVideoFeedback.favorite);
      final parts = <String>[
        if (likedNow) '点赞',
        if (coinedNow) '投币',
        if (favedNow) '收藏',
      ];
      SmartDialog.showToast(
        parts.length == 3
            ? '三连成功！'
            : parts.isEmpty
            ? '已经三连过了'
            : '已完成：${parts.join('、')}',
      );
    } else {
      _setState(() => _tripleBusy = false);
      SmartDialog.showToast(result.toString());
    }
  }

  void _showCoinSheet() {
    if (_coinBusy || !_ensureLogin()) return;
    final remaining = 2 - _userCoinCount;
    if (remaining <= 0) {
      SmartDialog.showToast('这个视频已经投满 2 个币了');
      return;
    }
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    _setState(() => _panel = _ShortVideoPanel.coin);
    _settleWatch();
    widget.onPanelChanged?.call(true);
  }

  Future<void> _submitCoin(int amount, bool alsoLike) async {
    _closePanel();
    await _coin(multiply: amount, alsoLike: alsoLike);
  }

  Future<void> _coin({required int multiply, required bool alsoLike}) async {
    if (widget.preferences.haptics) HapticFeedback.lightImpact();
    _setState(() => _coinBusy = true);
    final aid = widget.item.aid ?? IdUtils.bv2av(_bvid);
    final result = await VideoHttp.coinVideo(
      aid: aid,
      multiply: multiply,
      selectLike: alsoLike ? 1 : 0,
    );
    if (!mounted) return;
    if (result case Success()) {
      _setState(() {
        _coinBusy = false;
        _isCoined = true;
        _userCoinCount += multiply;
        _coinCount += multiply;
        if (alsoLike && !_liked) {
          _feedback(ShortVideoFeedback.like);
          _liked = true;
          _likeCount++;
        }
      });
      _feedback(ShortVideoFeedback.coin);
      SmartDialog.showToast('成功投出 $multiply 个币');
    } else {
      _setState(() => _coinBusy = false);
      SmartDialog.showToast(result.toString());
    }
  }

  Future<void> _toggleFollow() async {
    if (_followBusy || !_ensureLogin()) return;
    final mid = _authorMid;
    if (mid == null) return;
    final newValue = !_isFollowing;
    if (widget.preferences.haptics) HapticFeedback.lightImpact();
    _setState(() {
      _followBusy = true;
      _isFollowing = newValue;
    });
    final result = await VideoHttp.relationMod(
      mid: mid,
      act: newValue ? 1 : 2,
      reSrc: 11,
    );
    if (!mounted) return;
    if (result case Success()) {
      _feedback(ShortVideoFeedback.follow, enabled: newValue);
      _setState(() => _followBusy = false);
      SmartDialog.showToast(newValue ? '关注成功' : '已取消关注');
    } else {
      _setState(() {
        _followBusy = false;
        _isFollowing = !newValue;
      });
      SmartDialog.showToast(result.toString());
    }
  }

  Future<void> _openFullscreen() => _openDetail(fullscreen: true);

  Future<void> _toggleSubtitles() async {
    _setState(() => _subtitlesEnabled = !_subtitlesEnabled);
    try {
      await GStorage.setting.put(
        SettingBoxKey.shortVideoSubtitles,
        _subtitlesEnabled,
      );
    } catch (_) {
      SmartDialog.showToast('字幕设置保存失败');
    }
  }

  Future<void> _toggleDanmaku() async {
    _setState(() => _danmakuEnabled = !_danmakuEnabled);
    try {
      await GStorage.setting.put(
        SettingBoxKey.shortVideoDanmaku,
        _danmakuEnabled,
      );
    } catch (_) {
      SmartDialog.showToast('弹幕设置保存失败');
    }
  }

  Future<void> _openDanmakuInput() async {
    final source = _source;
    if (source == null || !_ensureLogin()) return;
    widget.onPanelChanged?.call(true);
    try {
      final sent = await showShortVideoDanmakuInput(
        context: context,
        cid: source.cid,
        bvid: _bvid,
        progressMs: _positionNotifier.value.inMilliseconds,
      );
      if (!mounted || sent == null) return;
      if (!_danmakuEnabled) {
        _setState(() => _danmakuEnabled = true);
        // Let the newly visible canvas subscribe before delivering this item.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || source != _source || !widget.current) return;
      }
      _localDanmaku.value = (
        text: sent.text,
        mode: sent.mode,
        color: sent.color,
        seq: ++_localDanmakuSeq,
      );
    } finally {
      if (mounted) widget.onPanelChanged?.call(false);
    }
  }

  Future<void> _openQualityMenu() async {
    final source = _source;
    final player = _player;
    if (source == null || player == null || _qualityBusy) return;
    _setState(() => _qualityBusy = true);
    widget.onPanelChanged?.call(true);
    try {
      if (_qualityUpdate case final pending?) await pending;
      final more = source.loadMoreQualities?.call();
      await _syncPlayback();
      if (!mounted || player != _player) return;
      final selected = await showModalBottomSheet<int>(
        context: context,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            child: FutureBuilder<void>(
              future: more,
              builder: (context, snapshot) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ListTile(title: Text('清晰度（当前可用）')),
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const LinearProgressIndicator(),
                  for (final quality
                      in (source.qualityUrls.keys.toList()
                        ..sort((a, b) => b.compareTo(a))))
                    ListTile(
                      title: Text(_qualityLabel(quality)),
                      trailing: quality == (_selectedQuality ?? source.quality)
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => Navigator.pop(context, quality),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      if (!mounted || player != _player || selected == null) {
        return;
      }
      if (selected != (_selectedQuality ?? source.quality)) {
        await _changeQuality(selected);
      }
      if (!mounted || player != _player) return;
      try {
        await PlaybackQuality.save(selected);
        _preferredQuality = selected;
      } catch (_) {
        SmartDialog.showToast('画质已切换，默认画质保存失败');
      }
    } catch (_) {
      if (mounted) SmartDialog.showToast('清晰度切换失败，请重试');
    } finally {
      if (mounted) {
        _setState(() => _qualityBusy = false);
        widget.onPanelChanged?.call(false);
        await _syncPlayback();
      }
    }
  }

  Future<void> _ensurePreferredQuality() async {
    if (_qualityBusy || _player == null || _source == null) return;
    if (_qualityUpdate case final pending?) return pending;
    late final Future<void> future;
    future =
        (() async {
          final player = _player;
          final source = _source;
          final preferred = await PlaybackQuality.preferred;
          if (!mounted ||
              !widget.active ||
              _qualityBusy ||
              player != _player ||
              source == null ||
              source != _source ||
              preferred == _preferredQuality) {
            return;
          }
          if (!source.qualityUrls.containsKey(preferred) &&
              source.loadMoreQualities != null) {
            await source.loadMoreQualities!();
            if (!mounted ||
                !widget.active ||
                player != _player ||
                source != _source) {
              return;
            }
          }
          _preferredQuality = preferred;
          final target = source.qualityFor(preferred);
          if (target != _selectedQuality) {
            // A preloaded neighbour may have opened before the user changed quality.
            // Keep a playable fallback if upgrading that neighbour fails.
            try {
              await _changeQuality(target);
            } catch (_) {}
          }
        })().whenComplete(() {
          if (identical(_qualityUpdate, future)) _qualityUpdate = null;
        });
    _qualityUpdate = future;
    return future;
  }

  Future<void> _changeQuality(int selected) async {
    final source = _source;
    final player = _player;
    if (source == null || player == null) return;
    final position = _positionNotifier.value;
    final start = position > Duration.zero ? position : null;
    final previousUrl = source.qualityUrls[_selectedQuality] ?? source.url;
    try {
      await player.open(
        Media(
          source.qualityUrls[selected]!,
          start: start,
          extras: _mediaExtras(source),
        ),
        play: false,
      );
      if (!mounted || player != _player) return;
      if (start != null) _positionNotifier.value = start;
      _setState(() => _selectedQuality = selected);
    } catch (_) {
      if (!mounted || player != _player) return;
      await player.open(
        Media(previousUrl, start: start, extras: _mediaExtras(source)),
        play: false,
      );
      if (mounted && player == _player && start != null) {
        _positionNotifier.value = start;
      }
      rethrow;
    }
  }

  String? get _partSummary {
    final detail = _detail;
    if (detail == null) return null;
    if (detail.hasParts) {
      final pages = detail.pages!;
      final currentCid = _source?.cid ?? widget.item.cid;
      final index = pages.indexWhere((p) => p.cid == currentCid);
      final partNum = index >= 0 ? index + 1 : 1;
      final suffix = _currentPartTitle?.trim().isNotEmpty == true
          ? ' · ${_currentPartTitle!.trim()}'
          : '';
      return '选集 P$partNum/${pages.length}$suffix';
    }
    if (detail.hasSeason) {
      final title = detail.ugcSeason?.title?.trim();
      return title?.isNotEmpty == true ? '合集 · $title' : '查看合集';
    }
    return null;
  }

  Future<void> _openDetailSheet() async {
    if (!mounted || _routeCovered) return;
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    widget.onPanelChanged?.call(true);
    ShortVideoDetailAction? action;
    try {
      action = await showShortVideoDetailSheet(
        context: context,
        title: widget.item.title,
        bvid: _bvid,
        currentCid: _source?.cid ?? widget.item.cid,
        viewCount: _viewCount,
        likeCount: _likeCount,
        coinCount: _coinCount,
        favoriteCount: _favoriteCount,
        detail: _detail,
      );
    } finally {
      if (mounted) widget.onPanelChanged?.call(false);
    }
    if (!mounted || action == null) return;
    switch (action) {
      case SelectPartAction(:final part):
        if (part.cid != null && part.cid != _source?.cid) {
          await _switchPart(part);
        }
      case SelectEpisodeAction(:final episode):
        _openEpisode(episode);
      case OpenFullDetailAction():
        await _openDetail();
    }
  }

  Future<void> _switchPart(Part part, {Duration? resumeAt}) async {
    final cid = part.cid;
    final player = _player;
    if (cid == null || player == null || _qualityBusy) return;
    _reportHistory(force: true);
    _setState(() => _qualityBusy = true);
    try {
      final nextSource = await widget.controller
          .sourceForPart(widget.item, cid)
          .timeout(const Duration(seconds: 20));
      if (!mounted || player != _player) return;
      final preferred = _preferredQuality ?? await PlaybackQuality.preferred;
      if (!mounted || player != _player) return;
      final targetQuality = nextSource.qualityFor(preferred);
      await player
          .open(
            Media(
              nextSource.qualityUrls[targetQuality] ?? nextSource.url,
              start: resumeAt,
              extras: _mediaExtras(nextSource),
            ),
            play: false,
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted || player != _player) return;
      _lastHeartbeatSec = -1;
      _heartbeatCompleted = false;
      _positionNotifier.value = resumeAt ?? Duration.zero;
      _setState(() {
        _source = nextSource;
        _partCid = cid;
        _selectedQuality = targetQuality;
        _currentPartTitle = part.part;
        if ((part.duration ?? 0) > 0) {
          _duration = Duration(seconds: part.duration!);
        }
      });
      if (resumeAt == null) {
        final label = 'P${part.page ?? ''} ${part.part ?? ''}'.trim();
        SmartDialog.showToast('已切换至 $label');
      }
    } catch (_) {
      if (mounted) SmartDialog.showToast('分P切换失败，请重试');
    } finally {
      if (mounted) {
        _setState(() => _qualityBusy = false);
        await _syncPlayback();
      }
    }
  }

  void _openEpisode(EpisodeItem episode) {
    final aid = episode.aid;
    if (aid == null) return;
    final bvid = episode.bvid ?? IdUtils.av2bv(aid);
    final cid = episode.cid ?? episode.page?.cid ?? 0;
    final dim = episode.page?.dimension ?? episode.arc?.dimension;
    final w = dim?.width ?? 0;
    final h = dim?.height ?? 0;
    widget.controller.startFrom(
      ShortVideoLaunch(
        item: RcmdVideoItemModel.fromJson({
          'id': aid,
          'bvid': bvid,
          'cid': cid,
          'goto': 'av',
          'title': episode.title ?? episode.arc?.title ?? '',
          'pic': episode.cover ?? episode.arc?.pic,
          'duration': episode.arc?.duration ?? episode.page?.duration ?? 0,
          'owner': {
            'mid': episode.arc?.author?.mid ?? _authorMid,
            'name': episode.arc?.author?.name ?? _authorName,
            'face': _authorFace,
          },
          'stat': {
            'view': episode.arc?.stat?.view,
            'danmaku': episode.arc?.stat?.danmaku,
          },
          if (w > 0 && h > 0)
            'uri': 'bilibili://video/$aid?player_width=$w&player_height=$h',
        }),
      ),
    );
  }

  Future<void> _openDetail({bool fullscreen = false}) async {
    final source = _source;
    if (source == null || _routeCovered) return;
    if (!mounted) return;
    await _openRoute(
      () => PageUtils.toVideoPage(
        aid: widget.item.aid,
        bvid: widget.item.bvid,
        cid: source.cid,
        cover: widget.item.cover,
        title: widget.item.title,
        isVertical: source.isVertical,
        progress: _positionNotifier.value.inMilliseconds,
        extraArguments: {
          'shortVideoController': widget.controller,
          'shortVideoFullscreen': fullscreen,
          'shortVideoBvid': _bvid,
          'shortVideoAutoplay': !_userPaused,
          'shortVideoOnReturn': (int cid, Duration position, bool inPip) {
            if (!mounted || cid <= 0 || source != _source) return;
            if (inPip) _userPaused = true;
            _returnPosition = (cid, position);
            if (!_routeCovered) unawaited(_restoreRoutePosition());
          },
        },
      ),
    );
  }

  Future<void> _openAuthor() async {
    final mid = _authorMid;
    if (mid == null) return;
    await _openRoute(() => Get.toNamed('/member?mid=$mid'));
  }

  Future<void> _openSearch() => _openRoute(() async {
    final launch = await showModalBottomSheet<ShortVideoLaunch>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ShortVideoSearchSheet(
        initialQuery: widget.controller.searchQuery ?? '',
        inSearchFeed: widget.controller.isSearchFeed,
        onExitSearch: () => unawaited(widget.controller.exitSearch()),
      ),
    );
    if (mounted && launch != null) widget.controller.startFrom(launch);
  });

  Future<void> _restoreRoutePosition() async {
    final player = _player;
    final target = _returnPosition;
    _returnPosition = null;
    if (!mounted) return;
    if (player == null || target == null) return _syncPlayback();
    final (cid, position) = target;
    if (cid != _source?.cid) {
      final part = _detail?.pages?.where((part) => part.cid == cid).firstOrNull;
      return _switchPart(part ?? Part(cid: cid), resumeAt: position);
    }
    try {
      await player.seek(position);
    } catch (error, stack) {
      logger.w('restore short-video progress', error: error, stackTrace: stack);
    }
    if (mounted && identical(player, _player)) await _syncPlayback();
  }

  Future<void> _openRoute(Future<dynamic>? Function() open) async {
    _routeCovered = true;
    await _syncPlayback();
    try {
      if (!mounted) return;
      await open();
    } finally {
      _routeCovered = false;
      if (mounted) {
        if (PlatformUtils.isMobile) {
          await portraitUpMode();
          await applyShortVideoSystemBars(widget.preferences.showStatusBar);
        }
        await _restoreRoutePosition();
      }
    }
  }

  Future<void> _openFavorite() async {
    if (_favoriteBusy || !_ensureLogin()) return;
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    final aid = widget.item.aid ?? IdUtils.bv2av(_bvid);
    _setState(() => _favoriteBusy = true);
    widget.onPanelChanged?.call(true);
    try {
      final previous = _isFavorited;
      final result = await showShortVideoFavSheet(
        context: context,
        aid: aid,
      );
      if (!mounted || result == null) return;
      if (result != previous) {
        _setState(() {
          _isFavorited = result;
          _favoriteCount = (_favoriteCount + (result ? 1 : -1)).clamp(
            0,
            1 << 31,
          );
        });
        _feedback(ShortVideoFeedback.favorite, enabled: result);
      }
    } finally {
      if (mounted) {
        _setState(() => _favoriteBusy = false);
        widget.onPanelChanged?.call(false);
      }
    }
  }

  Future<void> _openComments() async {
    if (_commentsOpen || !mounted) return;
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    final screen = MediaQuery.sizeOf(context);
    final ratio = _source?.displayAspectRatio ?? 16 / 9;
    final layout = ShortVideoCommentLayout.calculate(
      screen: screen,
      aspectRatio: ratio,
    );
    _commentExtent.value = screen.height > 0
        ? 1 - layout.videoHeight / screen.height
        : .5;
    _setState(() => _commentsOpen = true);
    _settleWatch();
    widget.onPanelChanged?.call(true);
    try {
      final aid = widget.item.aid ?? IdUtils.bv2av(_bvid);
      await showShortVideoComments(
        context: context,
        aid: aid,
        commentCount: _replyCount,
        videoAspectRatio: ratio,
        transitionAnimationController: _commentAnimation,
        onSheetExtentChanged: (extent) {
          if (mounted && _commentsOpen) _commentExtent.value = extent;
        },
        onOpenUser: (mid) => _openRoute(() => Get.toNamed('/member?mid=$mid')),
        onSeekTo: (position) async {
          final player = _player;
          if (player == null || _duration <= Duration.zero) return;
          final target = position > _duration ? _duration : position;
          await player.seek(target);
          if (mounted) {
            SmartDialog.showToast(
              '已跳转到 ${DurationUtils.formatDuration(target.inSeconds)}',
            );
          }
        },
        loadReplies: widget.loadReplies,
        onCountChanged: (count) {
          if (mounted && count != _replyCount) {
            _setState(() => _replyCount = count);
          }
        },
      );
    } catch (error, stackTrace) {
      logger.e(
        'open short-video comments',
        error: error,
        stackTrace: stackTrace,
      );
      SmartDialog.showToast('评论面板打开失败，请重试');
    } finally {
      // Keep the compact media viewport until the modal's exit animation ends.
      if (mounted && _commentAnimation.value > 0) {
        try {
          await _commentAnimation.reverse().orCancel;
        } on TickerCanceled {
          // Disposed while the sheet was exiting.
        }
      }
      if (mounted) {
        _setState(() => _commentsOpen = false);
        widget.onPanelChanged?.call(false);
      }
    }
  }

  void _closePanel() {
    _setState(() => _panel = _ShortVideoPanel.none);
    widget.onPanelChanged?.call(false);
  }

  Future<void> _share() async {
    if (widget.preferences.haptics) HapticFeedback.selectionClick();
    await ShareUtils.shareText(
      '${widget.item.title}\nhttps://www.bilibili.com/video/$_bvid',
    );
  }

  @override
  Widget build(BuildContext context) {
    // Transient system bars overlay playback without moving the controls.
    final topPadding = widget.preferences.showStatusBar
        ? MediaQuery.viewPaddingOf(context).top
        : 0.0;
    final compact = MediaQuery.sizeOf(context).height < 720;
    final showControls = !_cleanScreen && !_commentsOpen;
    // Legacy fill is ignored; cropping/stretching now requires explicit choice.
    final fit = _commentsOpen ? BoxFit.contain : widget.preferences.fit.fit;
    final aspectRatio = _commentsOpen ? null : widget.preferences.aspect.ratio;

    return PopScope(
      canPop:
          !widget.current || (_panel == _ShortVideoPanel.none && !_cleanScreen),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.current) {
          if (_panel != _ShortVideoPanel.none) {
            _closePanel();
          } else if (_cleanScreen) {
            unawaited(_exitCleanScreen());
          }
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: Listenable.merge([_commentAnimation, _commentExtent]),
              builder: (context, child) => TweenAnimationBuilder<double>(
                tween: Tween(begin: .5, end: _commentExtent.value),
                duration: const Duration(milliseconds: 180),
                child: child,
                builder: (context, extent, child) => LayoutBuilder(
                  builder: (context, constraints) {
                    final progress = Curves.easeOutCubic.transform(
                      _commentAnimation.value,
                    );
                    final height =
                        constraints.maxHeight * (1 - extent * progress);
                    return Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        key: const ValueKey('short-video-media-viewport'),
                        height: height,
                        width: constraints.maxWidth,
                        child: ClipRect(child: child),
                      ),
                    );
                  },
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.black),
                  if (_videoController != null)
                    RepaintBoundary(
                      child: Video(
                        controller: _videoController!,
                        aspectRatio: aspectRatio,
                        fit: fit,
                        fill: Colors.black,
                        controls: (_) => const SizedBox.shrink(),
                        // A single lifecycle owner preserves user pause and position.
                        pauseUponEnteringBackgroundMode: false,
                        resumeUponEnteringForegroundMode: false,
                      ),
                    ),
                  if (_danmakuEnabled && widget.current && _source != null)
                    Positioned.fill(
                      top: _commentsOpen ? 8 : topPadding + 65,
                      bottom: _commentsOpen ? 40 : 110,
                      child: ShortVideoDanmaku(
                        key: ValueKey(_source!.cid),
                        cid: _source!.cid,
                        fontSize: widget.preferences.danmakuFont,
                        opacity: widget.preferences.danmakuOpacity,
                        area: widget.preferences.danmakuArea,
                        position: _positionNotifier,
                        localDanmaku: _localDanmaku,
                        playing:
                            _canPlay &&
                            _playing &&
                            !_buffering &&
                            !_qualityBusy,
                        rate: _speeding ? _longPressRate : _baseRate,
                      ),
                    ),
                  IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _firstFrameReady ? 0 : 1,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (aspectRatio == null)
                            NetworkImgLayer(
                              src: widget.item.cover,
                              width: MediaQuery.sizeOf(context).width,
                              height: MediaQuery.sizeOf(context).height,
                              borderRadius: BorderRadius.zero,
                              getPlaceHolder: () =>
                                  const ColoredBox(color: Color(0xFF111318)),
                              fit: fit,
                            )
                          else
                            FittedBox(
                              fit: fit,
                              child: SizedBox(
                                width: 1000 * aspectRatio,
                                height: 1000,
                                child: NetworkImgLayer(
                                  src: widget.item.cover,
                                  width: 1000 * aspectRatio,
                                  height: 1000,
                                  borderRadius: BorderRadius.zero,
                                  getPlaceHolder: () => const ColoredBox(
                                    color: Color(0xFF111318),
                                  ),
                                  fit: BoxFit.fill,
                                ),
                              ),
                            ),
                          const ColoredBox(color: Color(0x52000000)),
                        ],
                      ),
                    ),
                  ),
                  IgnorePointer(
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        transitionBuilder: (child, animation) =>
                            ScaleTransition(
                              scale: CurvedAnimation(
                                parent: animation,
                                curve: Curves.easeOutBack,
                              ),
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            ),
                        child:
                            widget.active &&
                                _userPaused &&
                                !_playing &&
                                !_loading &&
                                _error == null
                            ? Container(
                                key: const ValueKey('paused'),
                                width: 66,
                                height: 66,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black.withValues(alpha: 0.4),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 44,
                                ),
                              )
                            : const SizedBox(key: ValueKey('playing')),
                      ),
                    ),
                  ),
                  if (widget.active &&
                      _error == null &&
                      (_loading ||
                          _buffering ||
                          (_videoController != null &&
                              !_firstFrameReady &&
                              !_userPaused)))
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          width: 48,
                          height: 48,
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.black.withValues(alpha: 0.48),
                            border: Border.all(color: Colors.white12),
                          ),
                          child: const CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.4,
                          ),
                        ),
                      ),
                    ),
                  if (_subtitlesEnabled && widget.current && _source != null)
                    Positioned.fill(
                      left: 20,
                      right: _cleanScreen || _commentsOpen ? 20 : 82,
                      top: _commentsOpen ? 8 : topPadding + 72,
                      bottom: _commentsOpen ? 12 : (_cleanScreen ? 32 : 225),
                      child: Align(
                        alignment:
                            widget.preferences.subtitles.position.alignment,
                        child: ShortVideoSubtitles(
                          key: ValueKey('subtitles-${_source!.cid}'),
                          preferences: widget.preferences.subtitles,
                          aid: widget.item.aid!,
                          bvid: _bvid,
                          cid: _source!.cid,
                          position: _positionNotifier,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (showControls)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.2, 0.58, 1],
                  colors: [
                    Color(0x99000000),
                    Color(0x18000000),
                    Colors.transparent,
                    Color(0xE8000000),
                  ],
                ),
              ),
            ),
          Positioned.fill(child: _playbackGestures()),
          IgnorePointer(
            child: Center(
              child: AnimatedScale(
                scale: _showDoubleTapLike ? 1.0 : 0.4,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutBack,
                child: AnimatedOpacity(
                  opacity: _showDoubleTapLike ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: const Icon(
                    Icons.favorite_rounded,
                    color: Color(0xFFFF6699),
                    size: 84,
                    shadows: [Shadow(blurRadius: 16, color: Colors.black54)],
                  ),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Center(
              child: ValueListenableBuilder(
                valueListenable: _seekPreview,
                builder: (context, position, _) => position == null
                    ? const SizedBox.shrink()
                    : _FeedStatusChip(
                        icon: Icons.compare_arrows_rounded,
                        label:
                            '${DurationUtils.formatDuration(position.inSeconds)} / '
                            '${DurationUtils.formatDuration(_duration.inSeconds)}',
                      ),
              ),
            ),
          ),
          if (_cleanScreen && !_commentsOpen && widget.current)
            Positioned(
              top: topPadding + 8,
              right: 12,
              child: FilledButton.tonalIcon(
                key: const ValueKey('exit-short-video-clean-screen'),
                onPressed: _exitCleanScreen,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.fullscreen_exit_rounded, size: 20),
                label: const Text('退出清屏'),
              ),
            ),
          if (showControls)
            Positioned(
              top: topPadding + 4,
              left: 8,
              right: 8,
              child: _PortraitTopBar(
                creatorFeed: widget.controller.isCreatorFeed,
                searchQuery: widget.controller.searchQuery,
                onExitSearch: widget.controller.isSearchFeed
                    ? () => unawaited(widget.controller.exitSearch())
                    : null,
                viewCount: _viewCount,
                onBack: Get.back,
                onSettings:
                    widget.onSettings ??
                    () => _openRoute(
                      () => Get.to(
                        () => const CommonSetting(
                          settingType: SettingType.shortVideoSetting,
                        ),
                      ),
                    ),
                onSearch: _openSearch,
                onMore: _openFeedMenu,
              ),
            ),
          if (_speeding)
            Positioned(
              top: topPadding + 66,
              left: 0,
              right: 0,
              child: Center(
                child: _FeedStatusChip(
                  icon: _speedLocked
                      ? Icons.lock_rounded
                      : Icons.fast_forward_rounded,
                  label: _speedLocked
                      ? '已锁定 ${FixedPlaybackSpeed.label(_longPressRate)} · 点此恢复'
                      : _speedLockArmed
                      ? '松手锁定 · ${FixedPlaybackSpeed.label(_longPressRate)}'
                      : _speedLockEnabled
                      ? '松开恢复 · 上滑锁定 · ${FixedPlaybackSpeed.label(_longPressRate)}'
                      : '松开恢复 · ${FixedPlaybackSpeed.label(_longPressRate)}',
                  onTap: _speedLocked ? _unlockFastPlayback : null,
                ),
              ),
            ),
          if (_error != null)
            Center(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 36),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: Colors.white,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          onPressed: _retry,
                          child: const Text('重新加载'),
                        ),
                        TextButton(
                          onPressed: widget.onNext,
                          child: const Text('下一条'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (showControls)
            Positioned(
              left: 16,
              right: 82,
              bottom: compact ? 78 : 84,
              child: _VideoDescription(
                item: widget.item,
                authorMid: _authorMid,
                authorName: _authorName,
                authorFace: _authorFace,
                partSummary: _partSummary,
                isFollowing: _isFollowing,
                followBusy: _followBusy,
                onAuthorTap: _openAuthor,
                onTitleTap: _openDetailSheet,
                onFollow: _toggleFollow,
              ),
            ),
          if (showControls)
            Positioned(
              right: 7,
              bottom: compact ? 84 : 94,
              child: Column(
                children: [
                  _ActionButton(
                    semanticLabel: _liked ? '取消点赞' : '点赞',
                    icon: _liked
                        ? Icons.thumb_up_alt
                        : Icons.thumb_up_alt_outlined,
                    color: _liked ? const Color(0xFFFF6699) : Colors.white,
                    active: _liked,
                    compact: compact,
                    busy: _likeBusy || _tripleBusy,
                    label: NumUtils.numFormat(_likeCount),
                    onPressed: _toggleLike,
                    onLongPress: _triggerTriple,
                  ),
                  SizedBox(height: compact ? 7 : 11),
                  _ActionButton(
                    semanticLabel: '投币',
                    icon: _isCoined
                        ? Icons.monetization_on_rounded
                        : Icons.monetization_on_outlined,
                    color: _isCoined ? const Color(0xFFFFC107) : Colors.white,
                    active: _isCoined,
                    compact: compact,
                    label: NumUtils.numFormat(_coinCount),
                    busy: _coinBusy,
                    onPressed: _showCoinSheet,
                  ),
                  SizedBox(height: compact ? 7 : 11),
                  _ActionButton(
                    semanticLabel: '评论',
                    icon: Icons.chat_bubble_rounded,
                    compact: compact,
                    label: _replyCount > 0
                        ? NumUtils.numFormat(_replyCount)
                        : '评论',
                    onPressed: _openComments,
                  ),
                  SizedBox(height: compact ? 7 : 11),
                  _ActionButton(
                    semanticLabel: '收藏',
                    icon: _isFavorited
                        ? Icons.star_rounded
                        : Icons.star_border_rounded,
                    color: _isFavorited
                        ? const Color(0xFFFFC107)
                        : Colors.white,
                    active: _isFavorited,
                    compact: compact,
                    busy: _favoriteBusy,
                    label: NumUtils.numFormat(_favoriteCount),
                    onPressed: _openFavorite,
                  ),
                  SizedBox(height: compact ? 7 : 11),
                  _ActionButton(
                    semanticLabel: '分享',
                    icon: Icons.share_rounded,
                    compact: compact,
                    label: NumUtils.numFormat(_shareCount),
                    onPressed: _share,
                  ),
                ],
              ),
            ),
          if (showControls)
            Positioned(
              left: 0,
              right: 0,
              bottom: 53,
              child: ShortVideoProgressBar(
                key: ValueKey(_source?.cid),
                onDraggingChanged: (dragging) {
                  _setScrubbing(dragging);
                  widget.onPanelChanged?.call(dragging);
                },
                positionListenable: _positionNotifier,
                duration: _duration,
                onSeek: _seekTo,
                haptics: widget.preferences.haptics,
              ),
            ),
          if (showControls)
            Positioned(
              left: 12,
              right: 12,
              bottom: 8,
              child: _BottomPlaybackBar(
                muted: widget.muted,
                subtitlesEnabled: _subtitlesEnabled,
                onSubtitles: _toggleSubtitles,
                danmakuEnabled: _danmakuEnabled,
                onDanmaku: _toggleDanmaku,
                onSendDanmaku: _openDanmakuInput,
                quality: _qualityLabel(
                  _selectedQuality ?? _source?.quality ?? 64,
                ),
                onQuality: _qualityBusy ? null : _openQualityMenu,
                onFullscreen: _openFullscreen,
                onToggleMuted: widget.onToggleMuted,
                onOpenDetail: _openDetail,
                speed: _baseRate,
                onSpeed: _openSpeedMenu,
              ),
            ),
          if (_panel != _ShortVideoPanel.none)
            Positioned.fill(
              child: _InlineBottomPanel(
                onDismiss: _closePanel,
                child: switch (_panel) {
                  _ShortVideoPanel.coin => _CoinPickerSheet(
                    maxCoins: 2 - _userCoinCount,
                    alreadyLiked: _liked,
                    onSubmit: _submitCoin,
                    haptics: widget.preferences.haptics,
                  ),
                  _ShortVideoPanel.none => const SizedBox.shrink(),
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _PortraitBackButton extends StatelessWidget {
  const _PortraitBackButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => _TopIconButton(
    icon: Icons.arrow_back_ios_new_rounded,
    tooltip: '返回',
    onPressed: onPressed,
  );
}

class _PortraitTopBar extends StatelessWidget {
  const _PortraitTopBar({
    this.creatorFeed = false,
    this.searchQuery,
    this.onExitSearch,
    required this.viewCount,
    required this.onBack,
    required this.onSettings,
    required this.onSearch,
    required this.onMore,
  });

  final int viewCount;
  final VoidCallback onBack;
  final VoidCallback onSettings;
  final VoidCallback onSearch;
  final VoidCallback? onExitSearch;
  final ValueChanged<BuildContext> onMore;
  final bool creatorFeed;
  final String? searchQuery;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _PortraitBackButton(onPressed: onBack),
        const SizedBox(width: 9),
        Expanded(
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.26),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    searchQuery ?? (creatorFeed ? 'UP投稿' : '推荐'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (searchQuery != null && onExitSearch != null)
                  Tooltip(
                    message: '退出搜索',
                    child: InkWell(
                      onTap: onExitSearch,
                      borderRadius: BorderRadius.circular(12),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          color: Colors.white70,
                          size: 16,
                        ),
                      ),
                    ),
                  ),
                Container(
                  width: 3,
                  height: 3,
                  margin: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFF6699),
                    shape: BoxShape.circle,
                  ),
                ),
                const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white70,
                  size: 16,
                ),
                Flexible(
                  child: Text(
                    NumUtils.numFormat(viewCount),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        _TopIconButton(
          icon: Icons.search_rounded,
          tooltip: '搜索',
          onPressed: onSearch,
        ),
        Builder(
          builder: (context) => _TopIconButton(
            icon: Icons.more_horiz_rounded,
            tooltip: '推荐操作',
            onPressed: () => onMore(context),
          ),
        ),
        _TopIconButton(
          icon: Icons.tune_rounded,
          tooltip: '竖屏设置',
          onPressed: onSettings,
        ),
      ],
    );
  }
}

class _TopIconButton extends StatelessWidget {
  const _TopIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      color: Colors.white,
      iconSize: 25,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(40),
        backgroundColor: Colors.black.withValues(alpha: 0.26),
        side: const BorderSide(color: Colors.white12),
        shadowColor: Colors.black54,
      ),
      icon: Icon(icon, shadows: const [Shadow(blurRadius: 8)]),
    );
  }
}

class _VideoDescription extends StatelessWidget {
  const _VideoDescription({
    required this.item,
    this.authorMid,
    required this.authorName,
    required this.authorFace,
    this.partSummary,
    required this.isFollowing,
    required this.followBusy,
    required this.onAuthorTap,
    required this.onTitleTap,
    required this.onFollow,
  });

  final BaseRcmdVideoItemModel item;
  final int? authorMid;
  final String? authorName;
  final String? authorFace;
  final String? partSummary;
  final bool isFollowing;
  final bool followBusy;
  final VoidCallback onAuthorTap;
  final VoidCallback onTitleTap;
  final VoidCallback onFollow;

  String _displayAuthorName(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return '未知UP主';
    try {
      return remarkedName(authorMid, trimmed);
    } catch (_) {
      return trimmed;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ownerLabel = _displayAuthorName(authorName);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SizedBox(
              width: 48,
              height: 48,
              child: Stack(
                children: [
                  GestureDetector(
                    onTap: onAuthorTap,
                    child: Container(
                      width: 40,
                      height: 40,
                      padding: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        border: Border.all(
                          color: const Color(0xFFFF6699),
                          width: 1.5,
                        ),
                        boxShadow: const [
                          BoxShadow(color: Colors.black45, blurRadius: 10),
                        ],
                      ),
                      child: NetworkImgLayer(
                        src: authorFace,
                        width: 36,
                        height: 36,
                        type: ImageType.avatar,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: ClipOval(
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: isFollowing ? '取消关注' : '关注UP主',
                          onPressed: followBusy ? null : onFollow,
                          style: IconButton.styleFrom(
                            foregroundColor: Colors.white,
                          ),
                          icon: Container(
                            key: const ValueKey('short-video-follow-badge'),
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF6699),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.2,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: followBusy
                                ? const SizedBox.square(
                                    dimension: 10,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.5,
                                      color: Colors.white,
                                    ),
                                  )
                                : Icon(
                                    isFollowing ? Icons.check : Icons.add,
                                    size: 14,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: GestureDetector(
                onTap: onAuthorTap,
                child: Text(
                  ownerLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(blurRadius: 8, color: Colors.black87)],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTitleTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  height: 1.36,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black87)],
                ),
              ),
              if (partSummary != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.42),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.playlist_play_rounded,
                        color: Colors.white,
                        size: 14,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          partSummary!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (item.rcmdReason?.trim().isNotEmpty == true) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white12),
            ),
            child: Text(
              item.rcmdReason!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.semanticLabel,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.onLongPress,
    this.color = Colors.white,
    this.active = false,
    this.compact = false,
    this.busy = false,
  });

  final String semanticLabel;
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final Color color;
  final bool active;
  final bool compact;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$semanticLabel，$label',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onPressed,
        onLongPress: busy ? null : onLongPress,
        child: SizedBox(
          width: 58,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: compact ? 40 : 44,
                height: compact ? 40 : 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? color.withValues(alpha: 0.2)
                      : Colors.black.withValues(alpha: 0.34),
                  border: Border.all(
                    color: active
                        ? color.withValues(alpha: 0.42)
                        : Colors.white12,
                  ),
                ),
                child: busy
                    ? const Padding(
                        padding: EdgeInsets.all(11),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        icon,
                        color: color,
                        size: compact ? 25 : 27,
                        shadows: const [
                          Shadow(blurRadius: 7, color: Colors.black87),
                        ],
                      ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  shadows: [Shadow(blurRadius: 6, color: Colors.black87)],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineBottomPanel extends StatelessWidget {
  const _InlineBottomPanel({
    required this.child,
    required this.onDismiss,
  });

  final Widget child;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) {},
      onVerticalDragUpdate: (_) {},
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onDismiss,
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.48)),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Transform.translate(
                offset: Offset(0, (1 - value) * 64),
                child: Opacity(opacity: value, child: child),
              ),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoinPickerSheet extends StatefulWidget {
  const _CoinPickerSheet({
    required this.maxCoins,
    required this.alreadyLiked,
    required this.onSubmit,
    required this.haptics,
  });

  final int maxCoins;
  final bool haptics;
  final bool alreadyLiked;
  final void Function(int amount, bool alsoLike) onSubmit;

  @override
  State<_CoinPickerSheet> createState() => _CoinPickerSheetState();
}

class _CoinPickerSheetState extends State<_CoinPickerSheet> {
  int _amount = 1;
  bool _alsoLike = true;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 17),
              const Text(
                '为喜欢的内容投币',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(child: _coinOption(context, 1)),
                  if (widget.maxCoins >= 2) ...[
                    const SizedBox(width: 12),
                    Expanded(child: _coinOption(context, 2)),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: widget.alreadyLiked || _alsoLike,
                onChanged: widget.alreadyLiked
                    ? null
                    : (value) => setState(() => _alsoLike = value),
                title: Text(widget.alreadyLiked ? '已经点赞' : '同时点赞'),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton(
                  onPressed: () => widget.onSubmit(
                    _amount,
                    !widget.alreadyLiked && _alsoLike,
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFF6699),
                    foregroundColor: Colors.white,
                  ),
                  child: Text('投 $_amount 个币'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _coinOption(BuildContext context, int amount) {
    final colorScheme = Theme.of(context).colorScheme;
    final selected = _amount == amount;
    return Material(
      color: selected
          ? const Color(0xFFFF6699).withValues(alpha: 0.12)
          : colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? const Color(0xFFFF6699)
              : colorScheme.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (widget.haptics) HapticFeedback.selectionClick();
          setState(() => _amount = amount);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 15),
          child: Column(
            children: [
              Icon(
                Icons.monetization_on_rounded,
                color: selected ? const Color(0xFFFFB300) : colorScheme.outline,
                size: 32,
              ),
              const SizedBox(height: 5),
              Text(
                '$amount 个硬币',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: selected ? const Color(0xFFFF6699) : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _qualityLabel(int code) =>
    VideoQuality.values
        .where((quality) => quality.code == code)
        .firstOrNull
        ?.shortDesc ??
    '$code';

class _BottomPlaybackBar extends StatelessWidget {
  const _BottomPlaybackBar({
    required this.muted,
    required this.onToggleMuted,
    required this.onOpenDetail,
    required this.speed,
    required this.onSpeed,
    required this.subtitlesEnabled,
    required this.onSubtitles,
    required this.danmakuEnabled,
    required this.onDanmaku,
    this.onSendDanmaku,
    required this.quality,
    required this.onQuality,
    required this.onFullscreen,
  });
  final bool muted, danmakuEnabled, subtitlesEnabled;
  final VoidCallback onSubtitles;
  final VoidCallback onToggleMuted, onOpenDetail, onDanmaku, onFullscreen;
  final VoidCallback? onQuality, onSendDanmaku;
  final double speed;
  final String quality;
  final ValueChanged<BuildContext> onSpeed;
  @override
  Widget build(BuildContext context) => Row(
    children: <Widget>[
      GestureDetector(
        onLongPress: onSendDanmaku,
        child: IconButton(
          tooltip: danmakuEnabled ? '关闭弹幕（长按发弹幕）' : '打开弹幕（长按发弹幕）',
          onPressed: onDanmaku,
          color: danmakuEnabled ? Colors.lightBlueAccent : Colors.white54,
          icon: const Icon(Icons.subtitles_outlined),
        ),
      ),
      IconButton(
        tooltip: subtitlesEnabled ? '关闭字幕' : '打开字幕',
        onPressed: onSubtitles,
        color: subtitlesEnabled ? Colors.lightBlueAccent : Colors.white54,
        icon: const Icon(Icons.closed_caption_outlined),
      ),
      TextButton(
        onPressed: onQuality,
        style: TextButton.styleFrom(
          minimumSize: Size.zero,
          padding: const EdgeInsets.symmetric(horizontal: 2),
        ),
        child: Text(
          quality,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
      Tooltip(
        message: '倍速',
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => onSpeed(context),
            style: TextButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 2),
            ),
            child: Text(
              '${speed}X',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ),
        ),
      ),
      IconButton(
        tooltip: muted ? '打开声音' : '静音',
        onPressed: onToggleMuted,
        color: Colors.white,
        icon: Icon(
          muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        ),
      ),
      IconButton(
        tooltip: '完整详情',
        onPressed: onOpenDetail,
        color: Colors.white,
        icon: const Icon(Icons.info_outline),
      ),
      IconButton(
        tooltip: '全屏',
        onPressed: onFullscreen,
        color: Colors.white,
        icon: const Icon(Icons.screen_rotation_rounded),
      ),
    ].map((child) => Expanded(child: child)).toList(),
  );
}

class _FeedStatusChip extends StatelessWidget {
  const _FeedStatusChip({
    required this.icon,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 17),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CenteredStatus extends StatelessWidget {
  const _CenteredStatus({
    required this.icon,
    required this.message,
    this.loading = false,
    this.actionText,
    this.onAction,
  });

  final IconData icon;
  final String message;
  final bool loading;
  final String? actionText;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 54, color: Colors.white70),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            if (loading) ...[
              const SizedBox(height: 18),
              const CircularProgressIndicator(color: Colors.white),
            ],
            if (actionText != null) ...[
              const SizedBox(height: 12),
              FilledButton(onPressed: onAction, child: Text(actionText!)),
            ],
          ],
        ),
      ),
    );
  }
}
