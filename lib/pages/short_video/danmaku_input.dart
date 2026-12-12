import 'package:PiliPlus/http/danmaku.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

typedef SentShortVideoDanmaku = ({String text, int mode, int color});

/// Lightweight bottom-sheet composer to send a danmaku directly from portrait.
Future<SentShortVideoDanmaku?> showShortVideoDanmakuInput({
  required BuildContext context,
  required int cid,
  required String bvid,
  required int progressMs,
}) {
  return showModalBottomSheet<SentShortVideoDanmaku>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => _ShortVideoDanmakuInputSheet(
      cid: cid,
      bvid: bvid,
      progressMs: progressMs,
    ),
  );
}

class _ShortVideoDanmakuInputSheet extends StatefulWidget {
  const _ShortVideoDanmakuInputSheet({
    required this.cid,
    required this.bvid,
    required this.progressMs,
  });

  final int cid;
  final String bvid;
  final int progressMs;

  @override
  State<_ShortVideoDanmakuInputSheet> createState() =>
      _ShortVideoDanmakuInputSheetState();
}

class _ShortVideoDanmakuInputSheetState
    extends State<_ShortVideoDanmakuInputSheet> {
  final _text = TextEditingController();
  int _mode = 1; // 1=滚动, 5=顶部, 4=底部
  int _color = 0xFFFFFF;
  bool _sending = false;

  static const _colors = <int>[
    0xFFFFFF,
    0xFE0302,
    0xFF7204,
    0xFFAA02,
    0xFFFF00,
    0x00CD00,
    0x4E6EF2,
    0xCC0273,
  ];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final msg = _text.text.trim();
    if (_sending || msg.isEmpty) return;
    setState(() => _sending = true);
    final res = await DanmakuHttp.shootDanmaku(
      oid: widget.cid,
      bvid: widget.bvid,
      msg: msg,
      mode: _mode,
      color: _color,
      progress: widget.progressMs,
    );
    if (!mounted) return;
    if (res.isSuccess) {
      SmartDialog.showToast('弹幕发送成功');
      Navigator.of(context).pop((text: msg, mode: _mode, color: _color));
    } else {
      setState(() => _sending = false);
      res.toast();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  for (final (mode, label) in const [
                    (1, '滚动'),
                    (5, '顶部'),
                    (4, '底部'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: _mode == mode,
                        visualDensity: VisualDensity.compact,
                        onSelected: _sending
                            ? null
                            : (_) => setState(() => _mode = mode),
                      ),
                    ),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final c in _colors)
                    GestureDetector(
                      onTap: _sending ? null : () => setState(() => _color = c),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Color(0xFF000000 | c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _color == c
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outlineVariant,
                            width: _color == c ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      autofocus: true,
                      enabled: !_sending,
                      maxLength: 100,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: '发一条友善的弹幕见证当下…',
                        counterText: '',
                        isDense: true,
                        filled: true,
                        fillColor: theme.colorScheme.surfaceContainerHighest,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: '发送弹幕',
                    onPressed: _sending ? null : _send,
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFFF6699),
                      foregroundColor: Colors.white,
                    ),
                    icon: _sending
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 18),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
