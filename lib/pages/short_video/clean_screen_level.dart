import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Claims vertical drags only. Horizontal drags go to the parent seek gesture,
/// and the middle third is left to the video pager.
class ShortVideoLevelDrag extends StatefulWidget {
  const ShortVideoLevelDrag({
    super.key,
    required this.icon,
    required this.read,
    required this.write,
    required this.travel,
    this.onEnd,
  });

  final IconData icon;
  final Future<double> Function() read;
  final Future<void> Function(double) write;
  final double travel;
  final ValueChanged<double>? onEnd;

  @override
  State<ShortVideoLevelDrag> createState() => _ShortVideoLevelDragState();
}

class _ShortVideoLevelDragState extends State<ShortVideoLevelDrag> {
  int _gesture = 0;
  double _delta = 0;
  double? _initial, _level, _pending;
  Future<void>? _writing;

  Future<void> _start() async {
    final gesture = ++_gesture;
    _delta = 0;
    try {
      await _writing;
      final initial = await widget.read();
      if (!mounted || gesture != _gesture) return;
      _initial = initial;
      _update(0);
    } catch (_) {
      // The platform may disallow access to its current level.
    }
  }

  void _update(double dy) {
    _delta -= dy / widget.travel;
    if (_initial case final initial?) {
      final level = (initial + _delta).clamp(0.0, 1.0);
      _delta = level - initial;
      if (_level == level) return;
      setState(() => _level = level);
      if (dy == 0 && _delta == 0) return;
      _pending = level;
      _writing ??= _flush();
    }
  }

  Future<void> _flush() async {
    try {
      while (mounted && _pending != null) {
        final level = _pending!;
        _pending = null;
        await Future.sync(() => widget.write(level));
      }
    } catch (_) {
      _pending = null;
    } finally {
      _writing = null;
    }
  }

  void _end() {
    _gesture++;
    _initial = null;
    if (_level case final level?) {
      if (_delta != 0) widget.onEnd?.call(level);
      setState(() => _level = null);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onVerticalDragStart: (_) => unawaited(_start()),
    onVerticalDragUpdate: (details) => _update(details.primaryDelta!),
    onVerticalDragEnd: (_) => _end(),
    onVerticalDragCancel: _end,
    child: Center(
      child: _level != null
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(widget.icon, color: Colors.white, size: 20),
                    Text(
                      '${(_level! * 100).round()}%',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                ),
              ),
            )
          : null,
    ),
  );
}
