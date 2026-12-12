import 'package:PiliPlus/http/fav.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/data.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

typedef ShortVideoFavFoldersLoader =
    Future<LoadingState<FavFolderData>> Function({
      required int mid,
      required int rid,
    });

typedef ShortVideoFavSubmitter =
    Future<LoadingState<void>> Function({
      required String resources,
      String? addIds,
      String? delIds,
    });

Future<LoadingState<FavFolderData>> _defaultLoadFolders({
  required int mid,
  required int rid,
}) => FavHttp.videoInFolder(mid: mid, rid: rid, type: 2);

/// Shows a favorite-folder picker sheet.
/// Returns `true` if the video is now in at least one folder, `false` if
/// removed from all folders, or `null` if dismissed/unchanged.
Future<bool?> showShortVideoFavSheet({
  required BuildContext context,
  required int aid,
  ShortVideoFavFoldersLoader loadFolders = _defaultLoadFolders,
  ShortVideoFavSubmitter submitFav = FavHttp.favVideo,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ShortVideoFavSheet(
      aid: aid,
      loadFolders: loadFolders,
      submitFav: submitFav,
    ),
  );
}

class _ShortVideoFavSheet extends StatefulWidget {
  const _ShortVideoFavSheet({
    required this.aid,
    required this.loadFolders,
    required this.submitFav,
  });

  final int aid;
  final ShortVideoFavFoldersLoader loadFolders;
  final ShortVideoFavSubmitter submitFav;

  @override
  State<_ShortVideoFavSheet> createState() => _ShortVideoFavSheetState();
}

class _ShortVideoFavSheetState extends State<_ShortVideoFavSheet> {
  List<FavFolderInfo> _folders = const [];
  final Set<int> _initial = {};
  final Set<int> _selected = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.loadFolders(
      mid: Accounts.main.mid,
      rid: widget.aid,
    );
    if (!mounted) return;
    if (res case Success(:final response)) {
      final list = response.list ?? const <FavFolderInfo>[];
      _initial.clear();
      _selected.clear();
      for (final folder in list) {
        if (folder.favState == 1) {
          _initial.add(folder.id);
          _selected.add(folder.id);
        }
      }
      // If not yet favorited anywhere, pre-select the default (first) folder so
      // users can confirm with a single tap or adjust to other folders.
      if (_selected.isEmpty && list.isNotEmpty) {
        _selected.add(list.first.id);
      }
      setState(() {
        _folders = list;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _error = res.toString();
      });
    }
  }

  Future<void> _confirm() async {
    if (_saving) return;
    final addIds = _selected.difference(_initial);
    final delIds = _initial.difference(_selected);
    if (addIds.isEmpty && delIds.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    final res = await widget.submitFav(
      resources: '${widget.aid}:2',
      addIds: addIds.isEmpty ? null : addIds.join(','),
      delIds: delIds.isEmpty ? null : delIds.join(','),
    );
    if (!mounted) return;
    if (res.isSuccess) {
      final favorited = _selected.isNotEmpty;
      SmartDialog.showToast(favorited ? '收藏成功' : '已取消收藏');
      Navigator.of(context).pop(favorited);
    } else {
      setState(() => _saving = false);
      res.toast();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '选择收藏夹',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 10),
                    FilledButton.tonal(
                      onPressed: _load,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              )
            else if (_folders.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('没有可用的收藏夹'),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _folders.length,
                  itemBuilder: (context, index) {
                    final folder = _folders[index];
                    final checked = _selected.contains(folder.id);
                    final isPrivate = (folder.attr & 1) == 1;
                    return CheckboxListTile(
                      value: checked,
                      onChanged: _saving
                          ? null
                          : (val) => setState(() {
                              if (val == true) {
                                _selected.add(folder.id);
                              } else {
                                _selected.remove(folder.id);
                              }
                            }),
                      title: Text(
                        folder.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${folder.mediaCount} 个内容 · ${isPrivate ? '私密' : '公开'}',
                      ),
                    );
                  },
                ),
              ),
            if (!_loading && _error == null && _folders.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton(
                    onPressed: _saving ? null : _confirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFFF6699),
                      foregroundColor: Colors.white,
                    ),
                    child: _saving
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            _selected.isEmpty
                                ? '取消收藏'
                                : '确认收藏（已选 ${_selected.length} 个）',
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
