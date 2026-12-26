import 'dart:async';

import 'package:PiliPlus/grpc/dm.dart';
import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

typedef ShortVideoLocalDanmaku = ({String text, int mode, int color, int seq});

/// Only the visible video loads comments, one six-minute segment at a time,
/// prefetching the next segment shortly before the boundary and respecting
/// global danmaku block rules.
class ShortVideoDanmaku extends StatefulWidget {
  const ShortVideoDanmaku({
    super.key,
    required this.cid,
    required this.position,
    required this.playing,
    required this.rate,
    this.fontSize = 18,
    this.opacity = .85,
    this.area = .45,
    this.filter,
    this.minWeight,
    this.blockTypes,
    this.localDanmaku,
    this.now = DateTime.now,
    this.loader = DmGrpc.dmSegMobile,
  });
  final double fontSize, opacity, area;
  final int cid;
  final ValueListenable<Duration> position;
  final bool playing;
  final double rate;
  final RuleFilter? filter;
  final int? minWeight;
  final Set<int>? blockTypes;
  final ValueListenable<ShortVideoLocalDanmaku?>? localDanmaku;
  final DateTime Function() now;
  final Future<LoadingState<DmSegMobileReply>> Function({
    required int cid,
    required int segmentIndex,
    int type,
  })
  loader;
  @override
  State<ShortVideoDanmaku> createState() => _ShortVideoDanmakuState();
}

class _ShortVideoDanmakuState extends State<ShortVideoDanmaku> {
  static const _segmentMs = 360000;
  static const _prefetchLeadMs = 30000;
  static const _retryCooldown = Duration(seconds: 15);
  static const _maxSegmentRetries = 3;

  DanmakuController<void>? _canvas;
  final _segments = <int, List<DanmakuElem>>{};
  final _pending = <int>{};
  final _failedAt = <int, DateTime>{};
  final _failedCount = <int, int>{};
  int _last = -1;
  int _lastLocalSeq = -1;

  Set<int> get _blockTypes {
    if (widget.blockTypes case final custom?) return custom;
    try {
      return DanmakuOptions.blockTypes;
    } catch (_) {
      return const {};
    }
  }

  int get _minWeight {
    if (widget.minWeight case final custom?) return custom;
    try {
      return DanmakuOptions.danmakuWeight;
    } catch (_) {
      return 0;
    }
  }

  RuleFilter? get _ruleFilter {
    if (widget.filter case final custom?) return custom;
    try {
      if (!DanmakuOptions.danmakuFilterEnabled) return null;
      final rule = Pref.danmakuFilterRule;
      return rule.isEmpty ? null : rule;
    } catch (_) {
      return null;
    }
  }

  DanmakuOption get _option {
    final blocked = _blockTypes;
    return DanmakuOption(
      fontSize: widget.fontSize,
      area: widget.area,
      duration: 8 / widget.rate,
      staticDuration: 4 / widget.rate,
      hideScroll: blocked.contains(2),
      hideBottom: blocked.contains(4),
      hideTop: blocked.contains(5),
      hideSpecial: true,
      massiveMode: false,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_tick);
    widget.localDanmaku?.addListener(_onLocalDanmaku);
  }

  @override
  void didUpdateWidget(covariant ShortVideoDanmaku oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_tick);
      widget.position.addListener(_tick);
    }
    if (oldWidget.localDanmaku != widget.localDanmaku) {
      oldWidget.localDanmaku?.removeListener(_onLocalDanmaku);
      widget.localDanmaku?.addListener(_onLocalDanmaku);
    }
    if (oldWidget.rate != widget.rate ||
        oldWidget.fontSize != widget.fontSize ||
        oldWidget.area != widget.area ||
        oldWidget.blockTypes != widget.blockTypes) {
      _canvas?.updateOption(_option);
    }
    _sync();
  }

  void _onLocalDanmaku() {
    final item = widget.localDanmaku?.value;
    if (item == null || item.seq == _lastLocalSeq || _canvas == null) return;
    _lastLocalSeq = item.seq;
    _canvas!.addDanmaku(
      DanmakuContentItem<void>(
        item.text,
        selfSend: true,
        color: Color(0xff000000 | (item.color & 0xffffff))
            .withValues(alpha: widget.opacity),
        type: switch (item.mode) {
          4 => DanmakuItemType.bottom,
          5 => DanmakuItemType.top,
          _ => DanmakuItemType.scroll,
        },
      ),
    );
  }

  void _sync() {
    if (widget.playing) {
      _canvas?.resume();
      _tick();
    } else {
      _canvas?.pause();
    }
  }

  bool _canLoadSegment(int segment) {
    if (_segments.containsKey(segment) || _pending.contains(segment)) {
      return false;
    }
    final attempts = _failedCount[segment] ?? 0;
    if (attempts >= _maxSegmentRetries) return false;
    final lastFail = _failedAt[segment];
    if (lastFail != null &&
        widget.now().difference(lastFail) < _retryCooldown) {
      return false;
    }
    return true;
  }

  Future<void> _load(int segment, {bool prefetch = false}) async {
    if (!_canLoadSegment(segment)) return;
    // Allow at most 1 active request normally, or 2 when prefetching the next
    // segment so seek bursts still cannot start unbounded requests.
    if (_pending.length >= (prefetch ? 2 : 1)) return;
    _pending.add(segment);
    try {
      final result = await widget.loader(
        cid: widget.cid,
        segmentIndex: segment,
      );
      if (!mounted) return;
      if (result case Success(:final response)) {
        final entries =
            response.elems
                .where((e) => e.mode >= 1 && e.mode <= 5)
                .take(6000)
                .toList()
              ..sort((a, b) => a.progress.compareTo(b.progress));
        if (_segments.length >= 3) _segments.remove(_segments.keys.first);
        _segments[segment] = entries;
        _failedAt.remove(segment);
        _failedCount.remove(segment);
      } else {
        _failedAt[segment] = widget.now();
        _failedCount[segment] = (_failedCount[segment] ?? 0) + 1;
      }
    } catch (_) {
      if (mounted) {
        _failedAt[segment] = widget.now();
        _failedCount[segment] = (_failedCount[segment] ?? 0) + 1;
      }
    } finally {
      _pending.remove(segment);
    }
  }

  void _tick() {
    if (!widget.playing || _canvas == null) return;
    final now = widget.position.value.inMilliseconds;
    final segment = now ~/ _segmentMs + 1;
    unawaited(_load(segment));
    if (now % _segmentMs >= _segmentMs - _prefetchLeadMs) {
      unawaited(_load(segment + 1, prefetch: true));
    }
    if (_last < 0 || now < _last || now - _last > 2000) {
      _canvas!.clear();
      _last = now - 1;
    }
    final entries = _segments[segment] ?? const <DanmakuElem>[];
    var low = 0;
    var high = entries.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (entries[mid].progress <= _last) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    // Most position ticks have no new comments. Skip all filter reads then.
    if (low == entries.length || entries[low].progress > now) {
      _last = now;
      return;
    }
    final minWeight = _minWeight;
    final ruleFilter = _ruleFilter;
    final blocked = _blockTypes;
    final blockColorful = blocked.contains(6);
    var count = 0;
    for (var index = low; index < entries.length; index++) {
      final entry = entries[index];
      if (entry.progress > now) break;
      if (entry.weight < minWeight) continue;
      if (ruleFilter != null && ruleFilter.remove(entry)) continue;
      final isScroll = entry.mode >= 1 && entry.mode <= 3;
      if ((isScroll && blocked.contains(2)) ||
          (entry.mode == 4 && blocked.contains(4)) ||
          (entry.mode == 5 && blocked.contains(5))) {
        continue;
      }
      if (count++ >= 12) break;
      final rgb = blockColorful ? 0xffffff : (entry.color & 0xffffff);
      _canvas!.addDanmaku(
        DanmakuContentItem<void>(
          entry.content,
          color: Color(0xff000000 | rgb).withValues(alpha: widget.opacity),
          type: switch (entry.mode) {
            4 => DanmakuItemType.bottom,
            5 => DanmakuItemType.top,
            _ => DanmakuItemType.scroll,
          },
        ),
      );
    }
    _last = now;
  }

  @override
  void dispose() {
    widget.position.removeListener(_tick);
    widget.localDanmaku?.removeListener(_onLocalDanmaku);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) => DanmakuScreen<void>(
          size: constraints.biggest,
          option: _option,
          createdController: (controller) {
            _canvas = controller;
            _sync();
          },
        ),
      ),
    ),
  );
}
