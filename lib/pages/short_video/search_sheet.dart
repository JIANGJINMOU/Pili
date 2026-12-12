import 'package:PiliPlus/models/common/search/video_search_type.dart';
import 'package:PiliPlus/pages/short_video/launch.dart';
import 'package:PiliPlus/pages/short_video/search_feed.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:material_ui/material_ui.dart';

class ShortVideoSearchSheet extends StatefulWidget {
  const ShortVideoSearchSheet({
    super.key,
    this.initialQuery = '',
    this.inSearchFeed = false,
    this.onExitSearch,
    this.feedFactory,
  });
  final String initialQuery;
  final bool inSearchFeed;
  final VoidCallback? onExitSearch;
  final ShortVideoSearchFeed Function(String)? feedFactory;
  @override
  State<ShortVideoSearchSheet> createState() => _ShortVideoSearchSheetState();
}

class _ShortVideoSearchSheetState extends State<ShortVideoSearchSheet> {
  static const _maxHistory = 12;

  late final _text = TextEditingController(text: widget.initialQuery);
  ShortVideoSearchOrder _order = ShortVideoSearchOrder.totalrank;
  List<String> _history = const [];
  ShortVideoSearchFeed? _feed;
  bool _busy = false;
  bool _continueSearch = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _history = _readHistory();
  }

  List<String> _readHistory() {
    try {
      final stored = GStorage.localCache.get(
        LocalCacheKey.shortVideoSearchHistory,
      );
      if (stored is List) {
        return stored.whereType<String>().where((s) => s.trim().isNotEmpty).toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> _recordHistory(String query) async {
    final next = [
      query,
      ..._history.where((item) => item != query),
    ].take(_maxHistory).toList();
    if (mounted) setState(() => _history = next);
    try {
      await GStorage.localCache.put(
        LocalCacheKey.shortVideoSearchHistory,
        next,
      );
    } catch (_) {}
  }

  Future<void> _clearHistory() async {
    if (mounted) setState(() => _history = const []);
    try {
      await GStorage.localCache.delete(LocalCacheKey.shortVideoSearchHistory);
    } catch (_) {}
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _resetResults() => setState(() {
    _feed = null;
    _error = null;
    _continueSearch = false;
  });

  void _selectQuery(String query) {
    _text.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _resetResults();
  }

  ShortVideoSearchFeed _createFeed(String query) =>
      widget.feedFactory?.call(query) ??
      ShortVideoSearchFeed(query, order: _order);

  Future<void> _submit() async {
    final query = _text.text.trim();
    if (_busy || query.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _continueSearch = false;
    });
    final feed = _feed?.query == query && _feed?.order == _order
        ? _feed!
        : _createFeed(query);
    _feed = feed;
    try {
      final items = await feed.load();
      if (!mounted) return;
      if (items.isNotEmpty) {
        await _recordHistory(query);
        if (!mounted) return;
        Navigator.of(context).pop(
          ShortVideoLaunch(
            item: items.first,
            searchFeed: feed,
            searchItems: items,
          ),
        );
      } else {
        setState(() {
          _continueSearch = !feed.ended;
          _error = feed.ended ? '没有找到标题、标签或 UP 主匹配的视频，试试其他关键词' : '这批结果暂无匹配，可以继续查找';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '搜索失败，请检查网络后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height:
              (media.size.height -
                  media.viewInsets.bottom -
                  media.padding.top) *
              .9,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('竖屏搜索', style: theme.textTheme.titleLarge),
                    ),
                    if (widget.inSearchFeed && widget.onExitSearch != null)
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () {
                                Navigator.of(context).pop();
                                widget.onExitSearch!();
                              },
                        icon: const Icon(Icons.explore_outlined, size: 18),
                        label: const Text('返回推荐'),
                      ),
                    IconButton(
                      tooltip: '关闭搜索',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _text,
                        enabled: !_busy,
                        maxLength: 100,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          labelText: '标题、标签或 UP 主',
                          hintText: '搜点感兴趣的内容',
                          counterText: '',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _text.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: '清空关键词',
                                  onPressed: _busy
                                      ? null
                                      : () => _selectQuery(''),
                                  icon: const Icon(Icons.close_rounded),
                                ),
                          filled: true,
                          fillColor: theme.colorScheme.surfaceContainerHighest,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onChanged: (_) => _resetResults(),
                        onSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final order in ShortVideoSearchOrder.values)
                            FilterChip(
                              label: Text(order.label),
                              selected: _order == order,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              onSelected: _busy
                                  ? null
                                  : (_) {
                                      setState(() => _order = order);
                                      _resetResults();
                                    },
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '从首个结果开始播放，上下滑动继续看相关视频',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _error!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        ),
                      if (_history.isNotEmpty) ...[
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '最近搜索',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            TextButton(
                              onPressed: _busy ? null : _clearHistory,
                              child: const Text('清空'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final item in _history)
                              ActionChip(
                                label: Text(item),
                                onPressed: _busy
                                    ? null
                                    : () => _selectQuery(item),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 20),
                      Text('分区快捷词', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text('点选填入关键词，也可以自由编辑', style: theme.textTheme.bodySmall),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final zone in VideoZoneType.values)
                            if (zone != VideoZoneType.all)
                              ChoiceChip(
                                label: Text(zone.label),
                                selected: _text.text.trim() == zone.label,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.padded,
                                visualDensity: VisualDensity.standard,
                                onSelected: _busy
                                    ? null
                                    : (_) => _selectQuery(zone.label),
                              ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: FilledButton.icon(
                  onPressed: _busy || _text.text.trim().isEmpty
                      ? null
                      : _submit,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    _busy
                        ? '正在搜索…'
                        : _continueSearch
                        ? '继续查找'
                        : '搜索并播放',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
