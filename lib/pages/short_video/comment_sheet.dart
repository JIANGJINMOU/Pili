import 'dart:async';

import 'dart:math' as math;

import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/image_grid/image_grid_view.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show Mode, ReplyInfo;
import 'package:PiliPlus/grpc/reply.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/reply.dart';
import 'package:PiliPlus/pages/short_video/comment_layout.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/image_type.dart';
import 'package:PiliPlus/models_new/reply/content.dart';
import 'package:PiliPlus/models_new/reply/cursor.dart';
import 'package:PiliPlus/models_new/reply/data.dart';
import 'package:PiliPlus/models_new/reply/level_info.dart';
import 'package:PiliPlus/models_new/reply/member.dart';
import 'package:PiliPlus/models_new/reply/pagination_reply.dart';
import 'package:PiliPlus/models_new/reply/picture.dart';
import 'package:PiliPlus/models_new/reply/reply.dart';
import 'package:PiliPlus/models_new/reply/reply_control.dart';
import 'package:PiliPlus/models_new/reply2reply/data.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/date_utils.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/num_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/user_whitelist.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
// Keep widgets, themes and MaterialLocalizations in the app's material_ui
// family. Flutter's material.dart uses different inherited/localization types.
import 'package:material_ui/material_ui.dart';

typedef ShortVideoReplyLoader = Future<LoadingState<ReplyData>> Function({
  required bool isLogin,
  required int oid,
  required String nextOffset,
  required int type,
  required int page,
  int sort,
});

typedef ShortVideoThreadLoader = Future<LoadingState<ReplyReplyData>> Function({
  required bool isLogin,
  required int oid,
  required int root,
  required int pageNum,
  required int type,
  bool isCheck,
});

typedef ShortVideoCommentSender = Future<LoadingState<void>> Function({
  required int type,
  required int oid,
  required String message,
  int? root,
  int? parent,
});

typedef ShortVideoCommentLiker = Future<LoadingState<void>> Function({
  required int type,
  required int oid,
  required int rpid,
  required int action,
});

Future<LoadingState<void>> _sendShortVideoComment({
  required int type,
  required int oid,
  required String message,
  int? root,
  int? parent,
}) async {
  final result = await VideoHttp.replyAdd(
    type: type,
    oid: oid,
    message: message,
    root: root,
    parent: parent,
  );
  return result.isSuccess ? const Success(null) : Error(result.toString());
}

/// Convert a gRPC [ReplyInfo] into the portrait comment model, preserving
/// emotes, pictures, user level, location, and preview sub-replies.
ReplyItemModel replyInfoToShortVideoModel(ReplyInfo info) {
  final member = info.member;
  final content = info.content;
  Map<String, ({String url, double size})>? emotes;
  if (content.emotes.isNotEmpty) {
    emotes = {
      for (final entry in content.emotes.entries)
        entry.key: (
          url: entry.value.hasWebpUrl()
              ? entry.value.webpUrl
              : entry.value.hasGifUrl()
              ? entry.value.gifUrl
              : entry.value.url,
          size: (entry.value.size.toInt() > 0 ? entry.value.size.toInt() : 1) *
              20.0,
        ),
    };
  }
  final pictures = content.pictures.isEmpty
      ? null
      : content.pictures
            .map(
              (pic) => ReplyPicture(
                imgSrc: pic.imgSrc,
                imgWidth: pic.imgWidth.toInt(),
                imgHeight: pic.imgHeight.toInt(),
                imgSize: pic.imgSize,
                playGifThumbnail: pic.playGifThumbnail,
              ),
            )
            .toList();
  final timeDesc = info.replyControl.timeDesc.isNotEmpty
      ? info.replyControl.timeDesc
      : (info.ctime.toInt() > 0
            ? DateFormatUtils.dateFormat(info.ctime.toInt())
            : null);
  return ReplyItemModel(
    rpid: info.id.toInt(),
    oid: info.oid.toInt(),
    type: info.type.toInt(),
    mid: info.mid.toInt(),
    root: info.root.toInt(),
    parent: info.parent.toInt(),
    count: info.count.toInt(),
    rcount: info.count.toInt(),
    ctime: info.ctime.toInt(),
    like: info.like.toInt(),
    action: info.replyControl.action.toInt(),
    member: ReplyMember(
      mid: member.mid.toString(),
      uname: member.name,
      avatar: member.face,
      levelInfo: LevelInfo(currentLevel: member.level.toInt()),
    ),
    content: ReplyContent(
      message: content.message,
      pictures: pictures,
      emotes: emotes,
    ),
    replyControl: ReplyControl(
      timeDesc: timeDesc,
      location: info.replyControl.hasLocation()
          ? info.replyControl.location
          : null,
    ),
    replies: info.replies.isEmpty
        ? null
        : info.replies.map(replyInfoToShortVideoModel).toList(),
  );
}

/// Apply the app's comment filter rules (blocked UIDs, blacklist, min level,
/// message & username regexes, whitelist) to portrait replies.
bool shouldHideShortVideoReply(ReplyItemModel item) {
  try {
    final mid = item.mid ?? int.tryParse(item.member?.mid ?? '');
    if (mid != null) {
      if (ReplyGrpc.replyBlockedMids.isNotEmpty &&
          ReplyGrpc.replyBlockedMids.containsKey(mid)) {
        return true;
      }
      if (UserWhitelist.contains(mid)) return false;
      if (GlobalData().blackMids.contains(mid)) return true;
    }
    final level = item.member?.levelInfo?.currentLevel;
    if (ReplyGrpc.replyMinLevel > 0 &&
        level != null &&
        level < ReplyGrpc.replyMinLevel) {
      return true;
    }
    final message = item.content?.message ?? '';
    if (ReplyGrpc.enableFilter &&
        ReplyGrpc.replyRegExp.any((r) => r.hasMatch(message))) {
      return true;
    }
    final uname = item.member?.uname ?? '';
    if (ReplyGrpc.enableUpNameFilter &&
        uname.isNotEmpty &&
        ReplyGrpc.replyUpNameRegExp.any((r) => r.hasMatch(uname))) {
      return true;
    }
  } catch (_) {}
  return false;
}

String _displayReplyUserName(ReplyMember? member) {
  final raw = member?.uname?.trim();
  final fallback = raw?.isNotEmpty == true ? raw! : '用户';
  final mid = int.tryParse(member?.mid ?? '');
  try {
    return remarkedName(mid, fallback);
  } catch (_) {
    return fallback;
  }
}

/// Default gRPC loader for portrait main comments: applies all user filters
/// and returns full emotes, pictures, top replies, and accurate cursor counts.
Future<LoadingState<ReplyData>> loadShortVideoReplies({
  required bool isLogin,
  required int oid,
  required String nextOffset,
  required int type,
  required int page,
  int sort = 1,
}) async {
  final res = await ReplyGrpc.mainList(
    type: type,
    oid: oid,
    mode: sort == 0 ? Mode.MAIN_LIST_TIME : Mode.MAIN_LIST_HOT,
    offset: nextOffset.isEmpty ? null : nextOffset,
  );
  return switch (res) {
    Success(:final response) => Success(
      ReplyData(
        cursor: ReplyCursor(
          allCount: response.subjectControl.count.toInt(),
          isEnd:
              response.cursor.isEnd ||
              response.paginationReply.nextOffset.isEmpty,
          paginationReply: PaginationReply(
            nextOffset: response.paginationReply.nextOffset,
          ),
        ),
        topReplies: response.hasUpTop()
            ? [replyInfoToShortVideoModel(response.upTop)]
            : null,
        replies: response.replies.map(replyInfoToShortVideoModel).toList(),
      ),
    ),
    Error(:final errMsg, :final code) => Error(errMsg, code: code),
    Loading() => LoadingState.loading(),
  };
}

Future<LoadingState<ReplyReplyData>> loadShortVideoThread({
  required bool isLogin,
  required int oid,
  required int root,
  required int pageNum,
  required int type,
  bool isCheck = false,
}) => ReplyHttp.replyReplyList(
  isLogin: isLogin,
  oid: oid,
  root: root,
  pageNum: pageNum,
  type: type,
  isCheck: isCheck,
);

Future<void> showShortVideoComments({
  required BuildContext context,
  required int aid,
  required int commentCount,
  required ValueChanged<int> onCountChanged,
  double? videoAspectRatio,
  AnimationController? transitionAnimationController,
  ValueChanged<double>? onSheetExtentChanged,
  Future<void> Function(int mid)? onOpenUser,
  Future<void> Function(Duration position)? onSeekTo,
  ShortVideoReplyLoader loadReplies = loadShortVideoReplies,
  ShortVideoThreadLoader loadThread = loadShortVideoThread,
  ShortVideoCommentSender sendComment = _sendShortVideoComment,
  ShortVideoCommentLiker likeComment = ReplyHttp.likeReply,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    transitionAnimationController: transitionAnimationController,
    enableDrag: true,
    isDismissible: true,
    barrierColor: Colors.transparent,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final screenHeight = MediaQuery.sizeOf(sheetContext).height;
      final inset = MediaQuery.viewInsetsOf(sheetContext).bottom;
      final sheetHeight = videoAspectRatio == null
          ? math.min(
              screenHeight * .5,
              math.max(0.0, screenHeight - inset - 32),
            )
          : ShortVideoCommentLayout.calculate(
              screen: MediaQuery.sizeOf(sheetContext),
              aspectRatio: videoAspectRatio,
              keyboardInset: inset,
            ).sheetHeight;
      if (onSheetExtentChanged != null && screenHeight > 0) {
        final extent = ((sheetHeight + inset) / screenHeight).clamp(0.0, 1.0);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => onSheetExtentChanged(extent),
        );
      }
      return AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: SizedBox(
          key: const ValueKey('short-video-comment-panel'),
          height: sheetHeight,
          width: double.infinity,
          child: _ShortVideoCommentSheet(
            aid: aid,
            loadReplies: loadReplies,
            loadThread: loadThread,
            sendComment: sendComment,
            likeComment: likeComment,
            commentCount: commentCount,
            onOpenUser: onOpenUser,
            onSeekTo: onSeekTo,
            onClose: () => Navigator.of(sheetContext).pop(),
            onCountChanged: onCountChanged,
          ),
        ),
      );
    },
  );
}

class _ShortVideoCommentSheet extends StatefulWidget {
  const _ShortVideoCommentSheet({
    super.key,
    required this.aid,
    required this.loadReplies,
    required this.loadThread,
    required this.sendComment,
    required this.likeComment,
    this.pendingLikes,
    required this.commentCount,
    required this.onClose,
    required this.onCountChanged,
    this.onOpenUser,
    this.onSeekTo,
    this.root,
    this.onBack,
    this.onReplySent,
    this.onLikeChanged,
    this.focusComposer = false,
  });

  final int aid;
  final ShortVideoReplyLoader loadReplies;
  final ShortVideoThreadLoader loadThread;
  final ShortVideoCommentSender sendComment;
  final ShortVideoCommentLiker likeComment;
  final Set<int>? pendingLikes;
  final ReplyItemModel? root;
  final VoidCallback? onBack;
  final VoidCallback? onReplySent;
  final VoidCallback? onLikeChanged;
  final Future<void> Function(int mid)? onOpenUser;
  final Future<void> Function(Duration position)? onSeekTo;
  final bool focusComposer;
  final int commentCount;
  final VoidCallback onClose;
  final ValueChanged<int> onCountChanged;

  @override
  State<_ShortVideoCommentSheet> createState() =>
      _ShortVideoCommentSheetState();
}

class _ShortVideoCommentSheetState extends State<_ShortVideoCommentSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _threadAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 200),
  );
  bool _closingThread = false;
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final List<ReplyItemModel> _comments = [];
  late final Set<int> _pendingLikes = widget.pendingLikes ?? <int>{};
  bool _loading = true;
  bool _loadingMore = false;
  bool _sending = false;
  bool _isEnd = false;
  String? _error;
  String _nextOffset = '';
  int _page = 1;
  late int _sort;
  late int _count = widget.commentCount;
  ReplyItemModel? _activeThread;
  ReplyItemModel? _replyTo;
  bool _focusThreadComposer = false;
  int _loadGeneration = 0;
  String? _sendError;

  @override
  void initState() {
    super.initState();
    final sort = widget.root == null ? Pref.replySortType : Pref.reply2SortType;
    _sort = sort == .time ? 0 : 1;
    _scrollController.addListener(_onScroll);
    unawaited(_load(refresh: true));
    if (widget.focusComposer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _threadAnimation.dispose();
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_activeThread == null &&
        _error == null &&
        _scrollController.hasClients &&
        _scrollController.position.extentAfter < 320) {
      unawaited(_load());
    }
  }

  Future<void> _load({bool refresh = false, int emptyPagesLeft = 3}) async {
    if (!refresh && (_loading || _loadingMore || _isEnd)) {
      return;
    }
    final generation = refresh ? ++_loadGeneration : _loadGeneration;
    if (refresh) {
      _page = 1;
      _nextOffset = '';
      _isEnd = false;
      _error = null;
      setState(() {
        _loading = true;
        _loadingMore = false;
      });
    } else {
      setState(() => _loadingMore = true);
    }

    try {
      final List<ReplyItemModel> incoming;
      final int? total;
      final bool isEnd;
      String? nextOffset;
      final root = widget.root;
      // ReplyGrpc filters before conversion, while UP exemptions are available.
      final filteredByGrpc = root == null
          ? widget.loadReplies == loadShortVideoReplies
          : widget.loadThread == loadShortVideoThread;
      if (root == null) {
        final result = await widget.loadReplies(
          isLogin: Accounts.main.isLogin,
          oid: widget.aid,
          nextOffset: _nextOffset,
          type: 1,
          page: _page,
          sort: _sort,
        );
        if (result case Success(:final response)) {
          incoming = [
            if (refresh) ...?response.topReplies,
            ...?response.replies,
          ];
          total = response.cursor?.allCount;
          nextOffset = response.cursor?.paginationReply?.nextOffset;
          isEnd = response.cursor?.isEnd ?? incoming.isEmpty;
        } else {
          throw result;
        }
      } else if (filteredByGrpc) {
        final result = await ReplyGrpc.detailList(
          type: 1,
          oid: widget.aid,
          root: root.rpid!,
          rpid: 0,
          mode: _sort == 0 ? Mode.MAIN_LIST_TIME : Mode.MAIN_LIST_HOT,
          offset: _nextOffset.isEmpty ? null : _nextOffset,
        );
        if (result case Success(:final response)) {
          incoming = response.root.replies
              .map(replyInfoToShortVideoModel)
              .toList();
          total = response.root.count.toInt();
          nextOffset = response.paginationReply.nextOffset;
          isEnd = response.cursor.isEnd || nextOffset.isEmpty;
        } else {
          throw result;
        }
      } else {
        final result = await widget.loadThread(
          isLogin: Accounts.main.isLogin,
          oid: widget.aid,
          root: root.rpid!,
          pageNum: _page,
          type: 1,
        );
        if (result case Success(:final response)) {
          incoming = response.replies ?? [];
          total = response.page?.count ?? response.root?.rcount;
          final size = response.page?.size ?? 20;
          isEnd = total != null && size > 0
              ? _page * size >= total
              : incoming.isEmpty || incoming.length < size;
        } else {
          throw result;
        }
      }
      if (!mounted || generation != _loadGeneration) return;
      final known = refresh
          ? <int>{}
          : _comments.map((item) => item.rpid).whereType<int>().toSet();
      final unique = <ReplyItemModel>[];
      for (final item in incoming) {
        if (!filteredByGrpc && shouldHideShortVideoReply(item)) continue;
        final id = item.rpid;
        if (id != null && !known.add(id)) continue;
        if (!filteredByGrpc && item.replies != null) {
          item.replies = item.replies!
              .where((reply) => !shouldHideShortVideoReply(reply))
              .toList();
        }
        unique.add(item);
      }
      final stalled = nextOffset != null && nextOffset == _nextOffset;
      setState(() {
        if (refresh) _comments.clear();
        _comments.addAll(unique);
        _nextOffset = nextOffset ?? _nextOffset;
        _isEnd = isEnd || stalled;
        _page++;
        _loading = false;
        _loadingMore = false;
        _error = null;
        if (total != null) _count = total;
      });
      if (total != null) widget.onCountChanged(total);
      // A filtered or duplicate-only page may leave nothing to scroll.
      if (unique.isEmpty && !_isEnd && emptyPagesLeft > 0) {
        await _load(emptyPagesLeft: emptyPagesLeft - 1);
      }
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = error.toString();
      });
    }
  }

  void _openThread(ReplyItemModel item, {bool compose = false}) {
    if (_activeThread != null || item.rpid == null || item.rpid! <= 0) return;
    _focusNode.unfocus();
    setState(() {
      _activeThread = item;
      _focusThreadComposer = compose;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _threadAnimation.value = 1;
    } else {
      _threadAnimation.forward(from: 0);
    }
  }

  Future<void> _closeThread() async {
    if (_closingThread || _activeThread == null) return;
    FocusScope.of(context).unfocus();
    setState(() => _closingThread = true);
    if (MediaQuery.disableAnimationsOf(context)) {
      _threadAnimation.value = 0;
    } else {
      await _threadAnimation.reverse();
    }
    if (!mounted) return;
    setState(() {
      _activeThread = null;
      _closingThread = false;
    });
  }

  void _selectReply(ReplyItemModel item) {
    if (_sending) return;
    if (widget.root == null) {
      _openThread(item, compose: true);
    } else if (item.rpid != null && item.rpid! > 0) {
      setState(() {
        _replyTo = item;
        _sendError = null;
      });
      _focusNode.requestFocus();
    }
  }

  Future<void> _toggleSort() async {
    HapticFeedback.selectionClick();
    setState(() => _sort = _sort == 1 ? 0 : 1);
    await _load(refresh: true);
  }

  Future<void> _toggleCommentLike(ReplyItemModel item) async {
    if (!Accounts.main.isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    final rpid = item.rpid;
    if (rpid == null || !_pendingLikes.add(rpid)) return;
    final onLikeChanged = widget.onLikeChanged;
    final wasLiked = item.action == 1;
    final oldAction = item.action;
    final oldLikes = item.like;
    setState(() {
      item.action = wasLiked ? 0 : 1;
      item.like = ((item.like ?? 0) + (wasLiked ? -1 : 1)).clamp(0, 1 << 31);
    });
    try {
      final result = await widget.likeComment(
        type: 1,
        oid: widget.aid,
        rpid: rpid,
        action: wasLiked ? 0 : 1,
      );
      if (!result.isSuccess) throw result;
    } catch (_) {
      // Restore exact values, including zero/null counts; do not apply a
      // second delta to a model shared between the main and reply sheets.
      item
        ..action = oldAction
        ..like = oldLikes;
      if (mounted) {
        setState(() {});
        SmartDialog.showToast('点赞失败，请重试');
      }
    } finally {
      _pendingLikes.remove(rpid);
      // The thread can have closed while the request was pending. Its root
      // model is shared with the parent, which still needs to repaint rollback.
      onLikeChanged?.call();
    }
  }

  Future<void> _sendComment() async {
    if (_sending) return;
    if (!Accounts.main.isLogin) {
      setState(() => _sendError = '登录后才能发表评论');
      return;
    }
    final message = _textController.text.trim();
    if (message.isEmpty) return;
    FocusScope.of(context).unfocus();
    final target = _replyTo ?? widget.root;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final result = await widget.sendComment(
        type: 1,
        oid: widget.aid,
        message: message,
        root: widget.root?.rpid,
        parent: target?.rpid,
      );
      if (!mounted) return;
      if (result.isSuccess) {
        _textController.clear();
        setState(() {
          _count++;
          _replyTo = null;
        });
        widget.onCountChanged(_count);
        widget.onReplySent?.call();
        await _load(refresh: true);
      } else {
        setState(() => _sendError = result.toString());
      }
    } catch (error) {
      if (mounted) setState(() => _sendError = '发送失败，请重试');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final thread = _activeThread;
    final mainSheet = _buildSheet(context);
    return PopScope(
      canPop: thread == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _activeThread != null) _closeThread();
      },
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _threadAnimation,
          builder: (context, child) {
            final t = Curves.easeOutCubic.transform(_threadAnimation.value);
            return Stack(
              fit: StackFit.expand,
              children: [
                Offstage(
                  offstage: t == 1,
                  child: IgnorePointer(
                    ignoring: thread != null,
                    child: FractionalTranslation(
                      translation: Offset(-0.15 * t, 0),
                      child: mainSheet,
                    ),
                  ),
                ),
                if (child != null)
                  FractionalTranslation(
                    translation: Offset(1 - t, 0),
                    child: IgnorePointer(
                      ignoring: _closingThread,
                      child: child,
                    ),
                  ),
              ],
            );
          },
          child: thread == null
              ? null
              : _ShortVideoCommentSheet(
                  key: ValueKey(thread.rpid),
                  aid: widget.aid,
                  root: thread,
                  commentCount:
                      thread.rcount ??
                      thread.count ??
                      thread.replies?.length ??
                      0,
                  loadReplies: widget.loadReplies,
                  loadThread: widget.loadThread,
                  sendComment: widget.sendComment,
                  likeComment: widget.likeComment,
                  pendingLikes: _pendingLikes,
                  onOpenUser: widget.onOpenUser,
                  onSeekTo: widget.onSeekTo,
                  onLikeChanged: () {
                    if (mounted) setState(() {});
                  },
                  focusComposer: _focusThreadComposer,
                  onBack: _closeThread,
                  onClose: widget.onClose,
                  onCountChanged: (count) {
                    if (mounted) setState(() => thread.rcount = count);
                  },
                  onReplySent: () {
                    if (!mounted) return;
                    setState(() => _count++);
                    widget.onCountChanged(_count);
                  },
                ),
        ),
      ),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: colorScheme.outlineVariant,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                SizedBox(
                  width: 92,
                  child: TextButton.icon(
                    onPressed: widget.root == null
                        ? _toggleSort
                        : widget.onBack,
                    icon: Icon(
                      widget.root == null
                          ? Icons.swap_vert_rounded
                          : Icons.arrow_back_ios_new_rounded,
                      size: 17,
                    ),
                    label: Text(
                      widget.root == null ? (_sort == 1 ? '热门' : '最新') : '评论',
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    widget.root != null
                        ? '${NumUtils.numFormat(_count)} 条回复'
                        : (_count > 0
                              ? '${NumUtils.numFormat(_count)} 条评论'
                              : '评论'),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                SizedBox(
                  width: 92,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      tooltip: '关闭评论',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colorScheme.outlineVariant),
          Expanded(child: _buildCommentBody(colorScheme)),
          Divider(height: 1, color: colorScheme.outlineVariant),
          _buildComposer(colorScheme),
        ],
      ),
    );
  }

  Widget _buildCommentBody(ColorScheme colorScheme) {
    final hasRows = !_loading && _comments.isNotEmpty;
    return RefreshIndicator(
      onRefresh: () => _load(refresh: true),
      child: CustomScrollView(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (widget.root case final root?)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  key: const ValueKey('thread-root-comment'),
                  children: [
                    _ShortCommentTile(
                      item: root,
                      onLike: () => _toggleCommentLike(root),
                      onReply: () => _selectReply(root),
                      onOpenUser: widget.onOpenUser,
                      onSeekTo: widget.onSeekTo,
                    ),
                    Divider(height: 1, color: colorScheme.outlineVariant),
                  ],
                ),
              ),
            ),
          if (!hasRows)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildListBody(colorScheme),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              sliver: SliverList.builder(
                itemCount: _comments.length + 1,
                itemBuilder: (context, index) =>
                    _buildCommentRow(colorScheme, index),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildListBody(ColorScheme colorScheme) {
    if (_loading || _loadingMore) {
      return const Center(
        child: SizedBox.square(
          dimension: 32,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    }
    if (_error != null && _comments.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.forum_outlined, size: 44, color: colorScheme.outline),
              const SizedBox(height: 12),
              Text(
                _error!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              FilledButton.tonal(
                onPressed: () => _load(refresh: _page == 1),
                child: const Text('重新加载'),
              ),
            ],
          ),
        ),
      );
    }
    if (_comments.isEmpty) {
      if (!_isEnd) {
        return Center(
          child: TextButton(onPressed: _load, child: const Text('继续加载')),
        );
      }
      return Center(
        child: Text(
          widget.root == null ? '还没有评论，来抢沙发吧' : '还没有回复，来说两句吧',
          style: TextStyle(color: colorScheme.outline),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _buildCommentRow(ColorScheme colorScheme, int index) {
    if (index == _comments.length) {
      return InkWell(
        onTap: _isEnd || _loadingMore ? null : _load,
        child: SizedBox(
          height: 54,
          child: Center(
            child: _loadingMore
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(
                    _error != null ? '加载失败，点击重试' : (_isEnd ? '没有更多了' : '继续加载'),
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.outline,
                    ),
                  ),
          ),
        ),
      );
    }
    return _ShortCommentTile(
      item: _comments[index],
      onLike: () => _toggleCommentLike(_comments[index]),
      onReply: () => _selectReply(_comments[index]),
      onOpenUser: widget.onOpenUser,
      onSeekTo: widget.onSeekTo,
      onOpenThread: widget.root == null
          ? () => _openThread(_comments[index])
          : null,
    );
  }

  Widget _buildComposer(ColorScheme colorScheme) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_replyTo != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '回复 @${_displayReplyUserName(_replyTo!.member)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colorScheme.primary),
                    ),
                  ),
                  IconButton(
                    tooltip: '取消指定回复',
                    onPressed: _sending
                        ? null
                        : () => setState(() => _replyTo = null),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            if (_sendError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  _sendError!,
                  style: TextStyle(color: colorScheme.error),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    focusNode: _focusNode,
                    minLines: 1,
                    maxLines: 3,
                    enabled: !_sending,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendComment(),
                    decoration: InputDecoration(
                      hintText: !Accounts.main.isLogin
                          ? '登录后参与评论'
                          : widget.root == null
                          ? '留下你的精彩评论…'
                          : '回复 @${_displayReplyUserName((_replyTo ?? widget.root)!.member)}',
                      isDense: true,
                      filled: true,
                      fillColor: colorScheme.surfaceContainerHighest,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 11,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                IconButton.filled(
                  tooltip: '发送评论',
                  onPressed: _sending ? null : _sendComment,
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
                      : const Icon(Icons.arrow_upward_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortCommentTile extends StatelessWidget {
  const _ShortCommentTile({
    required this.item,
    required this.onLike,
    required this.onReply,
    this.onOpenThread,
    this.onOpenUser,
    this.onSeekTo,
  });

  final ReplyItemModel item;
  final VoidCallback onLike;
  final VoidCallback onReply;
  final VoidCallback? onOpenThread;
  final Future<void> Function(int mid)? onOpenUser;
  final Future<void> Function(Duration position)? onSeekTo;

  void _openUserProfile(String? rawMid) {
    final mid = int.tryParse(rawMid ?? '');
    if (mid == null || mid <= 0) return;
    if (onOpenUser case final open?) {
      unawaited(open(mid));
    } else {
      Get.toNamed('/member?mid=$mid');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final member = item.member;
    final replies = item.replies ?? const <ReplyItemModel>[];
    final pictures = item.content?.pictures
        ?.where((p) => p.imgSrc?.isNotEmpty == true)
        .toList();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => _openUserProfile(member?.mid),
            child: ClipOval(
              child: NetworkImgLayer(
                src: member?.avatar,
                width: 38,
                height: 38,
                type: ImageType.avatar,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: () => _openUserProfile(member?.mid),
                  child: Text(
                    _displayReplyUserName(member),
                    style: TextStyle(
                      color: colorScheme.outline,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                InkWell(
                  onTap: item.rpid == null ? null : onReply,
                  child: _ShortCommentMessage(
                    message: item.content?.message ?? '',
                    emotes: item.content?.emotes,
                    onSeekTo: onSeekTo,
                  ),
                ),
                if (pictures != null && pictures.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ImageGridView(
                    picArr: pictures
                        .map(
                          (pic) => ImageModel(
                            url: pic.imgSrc!,
                            width: pic.imgWidth,
                            height: pic.imgHeight,
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 5),
                Text(
                  [item.replyControl?.timeDesc, item.replyControl?.location]
                      .whereType<String>()
                      .where((value) => value.isNotEmpty)
                      .join('  '),
                  style: TextStyle(fontSize: 11.5, color: colorScheme.outline),
                ),
                TextButton(
                  onPressed: item.rpid == null ? null : onReply,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 32),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    alignment: Alignment.centerLeft,
                  ),
                  child: const Text('回复'),
                ),
                if (onOpenThread != null &&
                    (replies.isNotEmpty ||
                        (item.rcount ?? item.count ?? 0) > 0)) ...[
                  const SizedBox(height: 7),
                  InkWell(
                    onTap: onOpenThread,
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final reply in replies.take(2))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text:
                                          '${_displayReplyUserName(reply.member)}：',
                                      style: TextStyle(
                                        color: colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    ..._buildCommentSpans(
                                      reply.content?.message ?? '',
                                      emotes: reply.content?.emotes,
                                      colorScheme: colorScheme,
                                      fontSize: 13,
                                    ),
                                  ],
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              '共 ${item.rcount ?? item.count ?? replies.length} 条回复',
                              style: TextStyle(
                                color: colorScheme.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 4),
          InkResponse(
            onTap: onLike,
            radius: 24,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              child: Column(
                children: [
                  Icon(
                    item.action == 1
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    size: 20,
                    color: item.action == 1
                        ? const Color(0xFFFF6699)
                        : colorScheme.outline,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    NumUtils.numFormat(item.like ?? 0),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: colorScheme.outline,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final _commentTimestampPattern = RegExp(
  r'(?<![:：\d])(?:(\d{1,2})[:：])?([0-5]?\d)[:：]([0-5]\d)(?![:：\d])',
);

Duration? parseCommentTimestamp(String text) {
  final match = _commentTimestampPattern.firstMatch(text);
  if (match == null || match.group(0) != text) return null;
  final hours = match.group(1) != null ? int.parse(match.group(1)!) : 0;
  final minutes = int.parse(match.group(2)!);
  final seconds = int.parse(match.group(3)!);
  return Duration(hours: hours, minutes: minutes, seconds: seconds);
}

List<InlineSpan> _buildCommentSpans(
  String message, {
  Map<String, ({String url, double size})>? emotes,
  required ColorScheme colorScheme,
  double fontSize = 15,
  Future<void> Function(Duration position)? onSeekTo,
  List<TapGestureRecognizer>? recognizers,
}) {
  if (message.isEmpty) return const [];
  final tokens = <String>[
    if (emotes != null && emotes.isNotEmpty) ...emotes.keys.map(RegExp.escape),
    if (onSeekTo != null) _commentTimestampPattern.pattern,
    r'@[\w\u4e00-\u9fff\-]+',
  ];
  final pattern = RegExp(tokens.join('|'));
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in pattern.allMatches(message)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: message.substring(cursor, match.start)));
    }
    final token = match.group(0)!;
    if (emotes != null && emotes.containsKey(token)) {
      final emote = emotes[token]!;
      final dim = fontSize < 15 ? fontSize + 4 : emote.size;
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: NetworkImgLayer(
              src: emote.url,
              width: dim,
              height: dim,
              type: ImageType.emote,
            ),
          ),
        ),
      );
    } else if (onSeekTo != null) {
      final pos = parseCommentTimestamp(token);
      if (pos != null) {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => unawaited(onSeekTo(pos));
        recognizers?.add(recognizer);
        spans.add(
          TextSpan(
            text: token,
            style: TextStyle(
              color: colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
            recognizer: recognizer,
          ),
        );
      } else if (token.startsWith('@')) {
        spans.add(
          TextSpan(
            text: token,
            style: TextStyle(color: colorScheme.primary),
          ),
        );
      } else {
        spans.add(TextSpan(text: token));
      }
    } else if (token.startsWith('@')) {
      spans.add(
        TextSpan(
          text: token,
          style: TextStyle(color: colorScheme.primary),
        ),
      );
    } else {
      spans.add(TextSpan(text: token));
    }
    cursor = match.end;
  }
  if (cursor < message.length) {
    spans.add(TextSpan(text: message.substring(cursor)));
  }
  return spans;
}

class _ShortCommentMessage extends StatefulWidget {
  const _ShortCommentMessage({
    required this.message,
    this.emotes,
    this.onSeekTo,
  });

  final String message;
  final Map<String, ({String url, double size})>? emotes;
  final Future<void> Function(Duration position)? onSeekTo;

  @override
  State<_ShortCommentMessage> createState() => _ShortCommentMessageState();
}

class _ShortCommentMessageState extends State<_ShortCommentMessage> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final hasRich =
        (widget.emotes?.isNotEmpty ?? false) ||
        widget.message.contains('@') ||
        (widget.onSeekTo != null &&
            _commentTimestampPattern.hasMatch(widget.message));
    if (!hasRich) {
      return Text(
        widget.message,
        style: const TextStyle(fontSize: 15, height: 1.35),
      );
    }
    final spans = _buildCommentSpans(
      widget.message,
      emotes: widget.emotes,
      colorScheme: Theme.of(context).colorScheme,
      onSeekTo: widget.onSeekTo,
      recognizers: _recognizers,
    );
    return Text.rich(
      TextSpan(children: spans),
      style: const TextStyle(fontSize: 15, height: 1.35),
    );
  }
}
