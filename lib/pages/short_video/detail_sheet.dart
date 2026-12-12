import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:material_ui/material_ui.dart';

sealed class ShortVideoDetailAction {
  const ShortVideoDetailAction();
}

final class SelectPartAction extends ShortVideoDetailAction {
  const SelectPartAction(this.part);
  final Part part;
}

final class SelectEpisodeAction extends ShortVideoDetailAction {
  const SelectEpisodeAction(this.episode);
  final EpisodeItem episode;
}

final class OpenFullDetailAction extends ShortVideoDetailAction {
  const OpenFullDetailAction();
}

/// Bottom sheet showing full video title, description, stats, multi-P parts,
/// and collection/season episodes without leaving portrait playback.
Future<ShortVideoDetailAction?> showShortVideoDetailSheet({
  required BuildContext context,
  required String title,
  required String bvid,
  required int? currentCid,
  required int viewCount,
  required int likeCount,
  required int coinCount,
  required int favoriteCount,
  VideoDetailData? detail,
}) {
  return showModalBottomSheet<ShortVideoDetailAction>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colorScheme = theme.colorScheme;
      final parts = detail?.pages ?? const <Part>[];
      final sections = detail?.ugcSeason?.sections ?? const [];
      final episodes = [
        for (final s in sections) ...?s.episodes,
      ];
      final desc = detail?.desc?.trim();
      final pubdate = detail?.pubdate;
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * .75,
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
                        '视频简介与选集',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '复制链接',
                      onPressed: () => Utils.copyText(
                        'https://www.bilibili.com/video/$bvid',
                      ),
                      icon: const Icon(Icons.link_rounded),
                    ),
                    IconButton(
                      tooltip: '完整详情',
                      onPressed: () => Navigator.of(
                        sheetContext,
                      ).pop(const OpenFullDetailAction()),
                      icon: const Icon(Icons.open_in_new_rounded),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        detail?.title?.isNotEmpty == true
                            ? detail!.title!
                            : title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(
                            '播放 ${NumUtils.numFormat(viewCount)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                          Text(
                            '点赞 ${NumUtils.numFormat(likeCount)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                          Text(
                            '投币 ${NumUtils.numFormat(coinCount)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                          Text(
                            '收藏 ${NumUtils.numFormat(favoriteCount)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                          if (pubdate != null && pubdate > 0)
                            Text(
                              DateFormatUtils.dateFormat(pubdate),
                              style: TextStyle(
                                fontSize: 12,
                                color: colorScheme.outline,
                              ),
                            ),
                          Text(
                            bvid,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                      if (desc != null && desc.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: SelectableText(
                            desc,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                      if (parts.length > 1) ...[
                        const SizedBox(height: 18),
                        Text(
                          '分 P 选集（共 ${parts.length} P）',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final part in parts)
                          ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            selected: part.cid != null && part.cid == currentCid,
                            selectedTileColor: colorScheme.primaryContainer
                                .withValues(alpha: 0.45),
                            leading: Text(
                              'P${part.page ?? ''}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: part.cid == currentCid
                                    ? colorScheme.primary
                                    : colorScheme.outline,
                              ),
                            ),
                            title: Text(
                              part.part?.isNotEmpty == true
                                  ? part.part!
                                  : '第 ${part.page ?? ''} 集',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: part.duration != null && part.duration! > 0
                                ? Text(
                                    DurationUtils.formatDuration(
                                      part.duration!,
                                    ),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colorScheme.outline,
                                    ),
                                  )
                                : null,
                            onTap: part.cid == null
                                ? null
                                : () => Navigator.of(
                                    sheetContext,
                                  ).pop(SelectPartAction(part)),
                          ),
                      ],
                      if (episodes.length > 1) ...[
                        const SizedBox(height: 18),
                        Text(
                          '合集 · ${detail?.ugcSeason?.title ?? ''}（共 ${episodes.length} 集）',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (final ep in episodes)
                          ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            selected: ep.cid != null && ep.cid == currentCid,
                            selectedTileColor: colorScheme.primaryContainer
                                .withValues(alpha: 0.45),
                            title: Text(
                              ep.title?.isNotEmpty == true
                                  ? ep.title!
                                  : (ep.bvid ?? ''),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing:
                                ep.arc?.duration != null &&
                                    ep.arc!.duration! > 0
                                ? Text(
                                    DurationUtils.formatDuration(
                                      ep.arc!.duration!,
                                    ),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: colorScheme.outline,
                                    ),
                                  )
                                : null,
                            onTap: ep.aid == null || ep.cid == null
                                ? null
                                : () => Navigator.of(
                                    sheetContext,
                                  ).pop(SelectEpisodeAction(ep)),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
