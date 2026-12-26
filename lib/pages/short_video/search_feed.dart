import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/search.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';

enum ShortVideoSearchOrder {
  totalrank('totalrank', '综合排序'),
  click('click', '最多播放'),
  pubdate('pubdate', '最新发布');

  const ShortVideoSearchOrder(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

class ShortVideoSearchFeed {
  ShortVideoSearchFeed(
    String query, {
    this.order = ShortVideoSearchOrder.totalrank,
    this.fetch,
  }) : query = query.trim();

  late final _words = query
      .toLowerCase()
      .replaceAll('#', ' ')
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  final String query;
  final ShortVideoSearchOrder order;
  final Future<LoadingState<SearchVideoData>> Function(String, int)? fetch;
  int _page = 1;
  bool ended = false;

  String _searchableText(SearchVideoItemModel item) =>
      '${item.title} ${item.tag ?? ''} ${item.owner.name ?? ''}'.toLowerCase();

  bool _matchesStrict(SearchVideoItemModel item) {
    final text = _searchableText(item);
    return _words.isNotEmpty && _words.every(text.contains);
  }

  bool _matchesAny(SearchVideoItemModel item) {
    final text = _searchableText(item);
    return _words.isNotEmpty && _words.any(text.contains);
  }

  RcmdVideoItemModel _toVideoItem(SearchVideoItemModel v) =>
      RcmdVideoItemModel.fromJson({
        'id': v.aid,
        'bvid': v.bvid,
        'cid': v.cid,
        'goto': 'av',
        'title': v.title,
        'pic': v.cover,
        'duration': v.duration,
        'owner': {'mid': v.owner.mid, 'name': v.owner.name},
        'stat': {'view': v.stat.view, 'danmaku': v.stat.danmu},
      });

  Future<List<BaseRcmdVideoItemModel>> load() async {
    for (var batch = 0; batch < 3 && !ended; batch++) {
      final result =
          await (fetch?.call(query, _page) ??
              SearchHttp.searchByType<SearchVideoData>(
                searchType: SearchType.video,
                keyword: query,
                page: _page,
                order: order.apiValue,
                onSuccess: (_) {},
              ));
      if (result case Success(:final response)) {
        final items = response.list ?? [];
        final playable = items
            .where(
              (v) =>
                  (v.aid ?? 0) > 0 &&
                  v.isLive != true &&
                  v.isPugv != true &&
                  !RecommendFilter.searchShouldRemove(v.owner.mid, v.title),
            )
            .toList();
        var matched = playable.where(_matchesStrict).toList();
        if (matched.isEmpty && _words.length > 1) {
          // Relax multi-word searches when Bilibili returns synonym or
          // segmented matches that don't contain every token verbatim.
          matched = playable.where(_matchesAny).toList();
        }
        final videos = matched.map(_toVideoItem).toList();
        // The model may already have removed every blocked author on this page.
        final total = response.numResults;
        ended = total == null ? items.isEmpty : _page * 20 >= total;
        _page++;
        if (videos.isNotEmpty) return videos;
      } else {
        throw StateError('搜索失败，请重试');
      }
    }
    return [];
  }
}
