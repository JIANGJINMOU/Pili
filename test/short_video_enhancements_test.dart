import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart'
    show DanmakuElem, DmSegMobileReply;
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    as reply_pb;
import 'package:PiliPlus/grpc/reply.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/models/search/result.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/data.dart';
import 'package:PiliPlus/models_new/fav/fav_folder/list.dart';
import 'package:PiliPlus/models_new/reply/content.dart';
import 'package:PiliPlus/models_new/reply/cursor.dart';
import 'package:PiliPlus/models_new/reply/data.dart';
import 'package:PiliPlus/models_new/reply/level_info.dart';
import 'package:PiliPlus/models_new/reply/member.dart';
import 'package:PiliPlus/models_new/reply/reply.dart';
import 'package:PiliPlus/models_new/video/video_detail/arc.dart';
import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/page.dart';
import 'package:PiliPlus/models_new/video/video_detail/section.dart';
import 'package:PiliPlus/models_new/video/video_detail/ugc_season.dart';
import 'package:PiliPlus/pages/short_video/comment_sheet.dart';
import 'package:PiliPlus/pages/short_video/controller.dart';
import 'package:PiliPlus/pages/short_video/danmaku.dart';
import 'package:PiliPlus/pages/short_video/detail_sheet.dart';
import 'package:PiliPlus/pages/short_video/fav_sheet.dart';
import 'package:PiliPlus/pages/short_video/launch.dart';
import 'package:PiliPlus/pages/short_video/preferences.dart';
import 'package:PiliPlus/pages/short_video/recommendation/recommendation_storage.dart';
import 'package:PiliPlus/pages/short_video/recommendation/user_profile.dart';
import 'package:PiliPlus/pages/short_video/search_feed.dart';
import 'package:PiliPlus/pages/short_video/search_sheet.dart';
import 'package:PiliPlus/pages/short_video/view.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/services/audio_session.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:audio_session/audio_session.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
// ignore: depend_on_referenced_packages
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

class _StubWakelock extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

class _MemoryStorage extends RecommendationStorage {
  ShortVideoProfile value = ShortVideoProfile();

  @override
  ShortVideoProfile read() => value;

  @override
  Future<void> save(ShortVideoProfile profile) async {
    value = profile;
  }

  @override
  Future<void> clear() async {
    value = ShortVideoProfile();
  }
}

class _StubStreams implements PlayerStream {
  final playingEvents = StreamController<bool>.broadcast();
  final positionEvents = StreamController<Duration>.broadcast();
  final completedEvents = StreamController<bool>.broadcast();
  final errorEvents = StreamController<String>.broadcast();
  final bufferingEvents = StreamController<bool>.broadcast();

  @override
  Stream<bool> get playing => playingEvents.stream;
  @override
  Stream<Duration> get position => positionEvents.stream;
  @override
  Stream<bool> get completed => completedEvents.stream;
  @override
  Stream<Duration> get duration => Stream.value(const Duration(seconds: 120));
  @override
  Stream<bool> get buffering => bufferingEvents.stream;
  @override
  Stream<String> get error => errorEvents.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  Future<void> close() async {
    await playingEvents.close();
    await positionEvents.close();
    await completedEvents.close();
    await errorEvents.close();
    await bufferingEvents.close();
  }
}

class _StubPlayer implements Player {
  Media? openedMedia;
  final events = _StubStreams();
  bool playing = false;
  int opens = 0;
  int seeks = 0;
  Duration position = Duration.zero;
  double rate = 1;
  double volume = 0;

  @override
  PlayerStream get stream => events;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #setMediaHeader:
        return null;
      case #open:
        opens++;
        openedMedia = invocation.positionalArguments.first as Media;
        position = openedMedia!.start ?? Duration.zero;
      case #play:
        playing = true;
        events.playingEvents.add(true);
      case #pause:
        playing = false;
        events.playingEvents.add(false);
      case #setRate:
        rate = invocation.positionalArguments.first as double;
      case #setVolume:
        volume = invocation.positionalArguments.first as double;
      case #seek:
        seeks++;
        position = invocation.positionalArguments.first as Duration;
        events.positionEvents.add(position);
      case #dispose:
        playing = false;
      default:
        return super.noSuchMethod(invocation);
    }
    return Future<void>.value();
  }
}

class _StubFeedController extends ShortVideoController {
  _StubFeedController({
    List<BaseRcmdVideoItemModel>? seed,
  }) : super(
         storage: _MemoryStorage(),
         metadataLoader: (_) async => Success(seed ?? const []),
       ) {
    items.assignAll(
      seed ??
          [
            _rcmdItem(1, danmaku: 999),
            _rcmdItem(2, danmaku: 888),
          ],
    );
  }

  @override
  Future<ShortVideoSource> sourceFor(BaseRcmdVideoItemModel item) async =>
      ShortVideoSource(
        url: 'https://example.invalid/${item.aid}/720',
        cid: item.cid ?? item.aid! * 10,
        isVertical: true,
        quality: 64,
        qualityUrls: {
          64: 'https://example.invalid/${item.aid}/720',
          32: 'https://example.invalid/${item.aid}/480',
        },
      );
}

RcmdVideoItemModel _rcmdItem(
  int id, {
  String? title,
  int mid = 100,
  String author = '测试UP',
  int danmaku = 0,
  bool? vertical = true,
  int duration = 60,
  int view = 5000,
  int like = 200,
}) => RcmdVideoItemModel.fromJson({
  'id': id,
  'bvid': IdUtils.av2bv(id),
  'cid': id * 10,
  'goto': 'av',
  'title': title ?? '测试视频 $id',
  'duration': duration,
  'owner': {'mid': mid, 'name': author},
  'stat': {'view': view, 'like': like, 'danmaku': danmaku},
  if (vertical != null)
    'uri': vertical
        ? 'bilibili://video/$id?player_width=1080&player_height=1920'
        : 'bilibili://video/$id?player_width=1920&player_height=1080',
});

SearchVideoItemModel _searchVideo(
  int id,
  String title, {
  String tags = '',
  String desc = '',
  String author = '普通UP',
  int mid = 42,
}) => SearchVideoItemModel.fromJson({
  'aid': id,
  'bvid': IdUtils.av2bv(id),
  'title': title,
  'duration': '1:00',
  'tag': tags,
  'description': desc,
  'mid': mid,
  'author': author,
});

void _loginAccount(AccountType type, {int mid = 777}) {
  final prev = Accounts.accountMode[type.index];
  Accounts.accountMode[type.index] = LoginAccount(
    BiliCookieJar.fromJson({'DedeUserID': '$mid', 'bili_jct': 'csrf_test'}),
    'access_test',
    'refresh_test',
  );
  addTearDown(() => Accounts.accountMode[type.index] = prev);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late WakelockPlusPlatformInterface originalLock;
  final recordedRequests = <RequestOptions>[];
  Map<String, dynamic> Function(RequestOptions)? customHandler;

  setUpAll(() async {
    originalLock = wakelockPlusPlatformInstance;
    wakelockPlusPlatformInstance = _StubWakelock();
    dir = await Directory.systemTemp.createTemp('pili-portrait-enh-');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
    GStorage.video = await Hive.openBox('video', bytes: Uint8List(0));
    GStorage.localCache = await Hive.openBox('localCache', bytes: Uint8List(0));
    GStorage.userInfo = await Hive.openBox('userInfo', bytes: Uint8List(0));
    await GStorage.localCache.putAll({
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
      LocalCacheKey.mixinKey: 'test_mixin_key_0123456789abcdef',
    });
    Request();
    Request.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            recordedRequests.add(options);
            if (customHandler case final custom?) {
              final data = custom(options);
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: options.responseType == ResponseType.bytes
                      ? Uint8List(0)
                      : data,
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: options.responseType == ResponseType.bytes
                    ? Uint8List(0)
                    : {'code': -400, 'message': 'stub'},
              ),
            );
          },
        ),
      );
  });

  setUp(() async {
    recordedRequests.clear();
    customHandler = null;
    await GStorage.setting.clear();
    await GStorage.video.clear();
    await GStorage.localCache.clear();
    await GStorage.localCache.putAll({
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
      LocalCacheKey.mixinKey: 'test_mixin_key_0123456789abcdef',
    });
    await GStorage.setting.putAll({
      SettingBoxKey.buvid: 'test-buvid',
      SettingBoxKey.shortVideoPreload: false,
      SettingBoxKey.defaultVideoQa: 64,
      SettingBoxKey.defaultVideoQaCellular: 64,
    });
    GlobalData().blackMids = <int>{};
    GlobalData().whitelistMids = <int, String>{};
    GlobalData().remarkMids = <int, String>{};
    GlobalData().remarkReplaceName = false;
    ReplyGrpc.replyBlockedMids = <int, String>{};
    ReplyGrpc.replyMinLevel = 0;
    ReplyGrpc.replyRegExp = const [];
    ReplyGrpc.enableFilter = false;
    ReplyGrpc.replyUpNameRegExp = const [];
    ReplyGrpc.enableUpNameFilter = false;
    RecommendFilter.recommendBlockedMids = <int, String>{};
    RecommendFilter.rcmdRegExp = const [];
    RecommendFilter.enableFilter = false;
    RecommendFilter.rcmdUpNameRegExp = const [];
    RecommendFilter.enableUpNameFilter = false;
    RecommendFilter.minDurationForRcmd = 0;
    RecommendFilter.minPlayForRcmd = 0;
    RecommendFilter.minLikeRatioForRecommend = 0;
  });

  tearDown(Get.reset);

  tearDownAll(() async {
    wakelockPlusPlatformInstance = originalLock;
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Widget testApp(Widget home, {List<GetPage<dynamic>>? getPages}) =>
      GetMaterialApp(
        locale: const Locale('zh', 'CN'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        builder: FlutterSmartDialog.init(),
        getPages: getPages,
        home: home,
      );

  group('Batch 1: Bug fixes & comment sheet upgrade', () {
    test('parseCommentTimestamp parses mm:ss, h:mm:ss and full-width colons', () {
      expect(parseCommentTimestamp('01:23'), const Duration(minutes: 1, seconds: 23));
      expect(parseCommentTimestamp('1：05'), const Duration(minutes: 1, seconds: 5));
      expect(
        parseCommentTimestamp('1:02:03'),
        const Duration(hours: 1, minutes: 2, seconds: 3),
      );
      expect(parseCommentTimestamp('99:99'), isNull);
      expect(parseCommentTimestamp('hello'), isNull);
    });

    test('replyInfoToShortVideoModel maps emotes, pictures, level and sub-replies', () {
      final info = reply_pb.ReplyInfo(
        id: Int64(1001),
        oid: Int64(42),
        type: Int64(1),
        mid: Int64(999),
        count: Int64(5),
        like: Int64(88),
        ctime: Int64(1700000000),
        member: reply_pb.Member(
          mid: Int64(999),
          name: '评论者',
          face: 'https://example.invalid/face.jpg',
          level: Int64(6),
        ),
        content: reply_pb.Content(
          message: '看 01:23 [doge]',
          emotes: [
            MapEntry(
              '[doge]',
              reply_pb.Emote(
                text: '[doge]',
                url: 'https://example.invalid/doge.png',
                webpUrl: 'https://example.invalid/doge.webp',
                size: Int64(2),
              ),
            ),
          ],
          pictures: [
            reply_pb.Picture(
              imgSrc: 'https://example.invalid/pic.jpg',
              imgWidth: 400.0,
              imgHeight: 300.0,
            ),
          ],
        ),
        replyControl: reply_pb.ReplyControl(
          action: Int64(1),
          timeDesc: '2小时前',
          location: 'IP属地：上海',
        ),
      );

      final model = replyInfoToShortVideoModel(info);
      expect(model.rpid, 1001);
      expect(model.member?.uname, '评论者');
      expect(model.member?.levelInfo?.currentLevel, 6);
      expect(model.content?.emotes?['[doge]']?.url, 'https://example.invalid/doge.webp');
      expect(model.content?.emotes?['[doge]']?.size, 40.0);
      expect(model.content?.pictures?.single.imgSrc, 'https://example.invalid/pic.jpg');
      expect(model.replyControl?.location, 'IP属地：上海');
      expect(model.action, 1);
    });

    test('shouldHideShortVideoReply applies filters and honors whitelist', () {
      ReplyGrpc.replyMinLevel = 3;
      ReplyGrpc.replyRegExp = [RegExp('广告')];
      ReplyGrpc.enableFilter = true;
      ReplyGrpc.replyUpNameRegExp = [RegExp('营销号')];
      ReplyGrpc.enableUpNameFilter = true;
      GlobalData().blackMids = {500};
      GlobalData().whitelistMids = {600: '白名单用户'};
      ReplyGrpc.replyBlockedMids = {700: '评论屏蔽'};

      ReplyItemModel make({
        required int mid,
        String uname = '正常用户',
        int level = 5,
        String msg = '正常评论',
      }) => ReplyItemModel(
        rpid: mid,
        mid: mid,
        member: ReplyMember(
          mid: '$mid',
          uname: uname,
          levelInfo: LevelInfo(currentLevel: level),
        ),
        content: ReplyContent(message: msg),
      );

      expect(shouldHideShortVideoReply(make(mid: 1)), isFalse);
      expect(shouldHideShortVideoReply(make(mid: 2, level: 2)), isTrue);
      expect(shouldHideShortVideoReply(make(mid: 3, msg: '这里是广告')), isTrue);
      expect(shouldHideShortVideoReply(make(mid: 4, uname: '某营销号')), isTrue);
      expect(shouldHideShortVideoReply(make(mid: 500)), isTrue);
      expect(shouldHideShortVideoReply(make(mid: 700)), isTrue);
      // Whitelisted user bypasses blacklist / level / keyword rules.
      GlobalData().blackMids.add(600);
      expect(
        shouldHideShortVideoReply(make(mid: 600, level: 1, msg: '广告')),
        isFalse,
      );
    });

    testWidgets(
      'initial comment button does not copy danmaku count and avatar tap pauses playback',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final players = <_StubPlayer>[];
        addTearDown(() async {
          for (final p in players) {
            await p.events.close();
          }
        });
        final controller = _StubFeedController();
        addTearDown(controller.onClose);

        String? openedMember;
        GlobalData().remarkMids = {888: '老朋友备注'};
        GlobalData().remarkReplaceName = true;

        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: ShortVideoItem(
                item: _rcmdItem(1, danmaku: 999),
                controller: controller,
                active: true,
                preload: false,
                muted: false,
                onToggleMuted: () {},
                onRefresh: () {},
                onNext: () {},
                playerFactory: () async {
                  final p = _StubPlayer();
                  players.add(p);
                  return (player: p, video: null);
                },
                loadReplies: ({
                  required isLogin,
                  required oid,
                  required nextOffset,
                  required type,
                  required page,
                  sort = 1,
                }) async => Success(
                  ReplyData(
                    cursor: ReplyCursor(allCount: 15, isEnd: true),
                    replies: [
                      ReplyItemModel(
                        rpid: 10,
                        mid: 888,
                        member: ReplyMember(mid: '888', uname: '原昵称'),
                        content: ReplyContent(message: '高能在 00:45 处'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            getPages: [
              GetPage(
                name: '/member',
                page: () {
                  openedMember = Get.parameters['mid'];
                  return Scaffold(
                    body: TextButton(
                      onPressed: Get.back,
                      child: const Text('返回竖屏'),
                    ),
                  );
                },
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Must NOT display danmaku count (999) as comment count!
        expect(find.text('999'), findsNothing);
        expect(find.text('评论'), findsOneWidget);
        expect(players.single.playing, isTrue);

        // Open comment sheet and verify remarked name + avatar tap pauses video.
        await tester.tap(find.byIcon(Icons.chat_bubble_rounded));
        await tester.pumpAndSettle();
        expect(find.text('15 条评论'), findsOneWidget);
        expect(find.text('老朋友备注'), findsOneWidget);

        await tester.tap(find.text('老朋友备注'));
        await tester.pumpAndSettle();
        expect(openedMember, '888');
        expect(players.single.playing, isFalse);

        // Returning resumes playback.
        await tester.tap(find.text('返回竖屏'));
        await tester.pumpAndSettle();
        expect(players.single.playing, isTrue);

        await tester.tap(find.byTooltip('关闭评论'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('Batch 2: Playback capabilities, CDN/codec, audio focus & heartbeat', () {
    test('source resolution selects preferred codec, audio quality and volume data', () async {
      await GStorage.setting.putAll({
        SettingBoxKey.defaultVideoQa: 80,
        SettingBoxKey.preferCodecs: [
          VideoDecodeFormatType.HEVC.name,
          VideoDecodeFormatType.AVC.name,
        ],
        SettingBoxKey.defaultAudioQa: 30280,
      });
      customHandler = (options) {
        if (options.path.contains(Api.ugcUrl)) {
          return {
            'code': 0,
            'data': {
              'quality': 80,
              'accept_quality': [80],
              'volume': {
                'measured_i': -14.2,
                'measured_lra': 6.5,
                'measured_tp': -1.0,
                'measured_threshold': -24.0,
                'target_offset': -1.8,
                'target_i': -16.0,
                'target_tp': -1.5,
              },
              'dash': {
                'video': [
                  {
                    'id': 80,
                    'baseUrl': 'https://cdn.example/avc_1080.m4s',
                    'codecs': 'avc1.640028',
                    'codecid': 7,
                    'width': 1080,
                    'height': 1920,
                  },
                  {
                    'id': 80,
                    'baseUrl': 'https://cdn.example/hevc_1080.m4s',
                    'codecs': 'hev1.1.6.L120.90',
                    'codecid': 12,
                    'width': 1080,
                    'height': 1920,
                  },
                ],
                'audio': [
                  {
                    'id': 30216,
                    'baseUrl': 'https://cdn.example/audio_64k.m4s',
                  },
                  {
                    'id': 30280,
                    'baseUrl': 'https://cdn.example/audio_192k.m4s',
                  },
                ],
              },
            },
          };
        }
        return {'code': -400, 'message': 'unused'};
      };

      final controller = ShortVideoController(storage: _MemoryStorage());
      addTearDown(controller.onClose);
      final source = await controller.sourceFor(_rcmdItem(101));
      expect(source.quality, 80);
      expect(source.url, contains('hevc_1080.m4s'));
      expect(source.url, contains('audio_192k.m4s'));
      expect(source.isVertical, isTrue);
      expect(source.volume?.measuredI, closeTo(-14.2, 0.01));

      // sourceForPart resolves an explicit part cid without colliding cache.
      final part2 = await controller.sourceForPart(_rcmdItem(101), 9999);
      expect(part2.cid, 9999);
    });

    testWidgets(
      'AudioSessionHandler interrupts & resumes portrait playback, and heartbeat reports progress',
      (tester) async {
        _loginAccount(AccountType.heartbeat, mid: 321);
        final players = <_StubPlayer>[];
        addTearDown(() async {
          for (final p in players) {
            await p.events.close();
          }
        });
        final controller = _StubFeedController();
        addTearDown(controller.onClose);

        final session = AudioSessionHandler.forTest();

        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: ShortVideoItem(
                item: _rcmdItem(7),
                controller: controller,
                active: true,
                preload: false,
                muted: false,
                onToggleMuted: () {},
                onRefresh: () {},
                onNext: () {},
                playerFactory: () async {
                  final p = _StubPlayer();
                  players.add(p);
                  return (player: p, video: null);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final player = players.single;
        expect(player.playing, isTrue);
        expect(AudioSessionHandler.hasExternalClient, isTrue);

        // Simulate incoming call / transient audio interruption.
        session.handleInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await tester.pumpAndSettle();
        expect(player.playing, isFalse);

        // End of interruption automatically resumes portrait playback.
        session.handleInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await tester.pumpAndSettle();
        expect(player.playing, isTrue);

        // Headphone unplugged pauses playback.
        session.handleBecomingNoisyForTest();
        await tester.pumpAndSettle();
        expect(player.playing, isFalse);

        // Resume and emit forward progress + completion -> heartbeat fires.
        await tester.tapAt(const Offset(180, 300));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(player.playing, isTrue);

        player.events.positionEvents.add(const Duration(seconds: 25));
        await tester.pumpAndSettle();
        player.events.completedEvents.add(true);
        await tester.pumpAndSettle();

        final heartbeats = recordedRequests
            .where((r) => r.path.contains(Api.heartBeat))
            .toList();
        expect(heartbeats, isNotEmpty);
        expect(
          heartbeats.any((r) => (r.data as Map)['played_time'] == -1),
          isTrue,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        expect(AudioSessionHandler.hasExternalClient, isFalse);
      },
    );
  });

  group('Batch 3: Gestures, double-tap config, long-press lock & high-freq actions', () {
    test('ShortVideoDoubleTapAction persists cleanly and falls back on malformed values', () {
      expect(
        ShortVideoPreferences.fromMap({}).doubleTapAction,
        ShortVideoDoubleTapAction.cleanScreen,
      );
      expect(
        ShortVideoPreferences.fromMap({
          SettingBoxKey.shortVideoDoubleTapAction: 'like',
        }).doubleTapAction,
        ShortVideoDoubleTapAction.like,
      );
      expect(
        ShortVideoPreferences.fromMap({
          SettingBoxKey.shortVideoDoubleTapAction: 'playPause',
        }).doubleTapAction,
        ShortVideoDoubleTapAction.playPause,
      );
      expect(
        ShortVideoPreferences.fromMap({
          SettingBoxKey.shortVideoDoubleTapAction: 'bogus',
        }).doubleTapAction,
        ShortVideoDoubleTapAction.cleanScreen,
      );
    });

    testWidgets(
      'normal mode supports horizontal seek, double-tap play/pause, custom long-press speed & slide-up lock',
      (tester) async {
        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await GStorage.video.put(VideoBoxKey.longPressSpeedDefault, 2.5);
        await GStorage.setting.put(SettingBoxKey.enableLongPressSpeedLock, true);

        final players = <_StubPlayer>[];
        addTearDown(() async {
          for (final p in players) {
            await p.events.close();
          }
        });
        final controller = _StubFeedController();
        addTearDown(controller.onClose);

        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: ShortVideoItem(
                item: _rcmdItem(3),
                controller: controller,
                active: true,
                preload: false,
                muted: false,
                preferences: const ShortVideoPreferences(
                  doubleTapAction: ShortVideoDoubleTapAction.playPause,
                ),
                onToggleMuted: () {},
                onRefresh: () {},
                onNext: () {},
                playerFactory: () async {
                  final p = _StubPlayer();
                  players.add(p);
                  return (player: p, video: null);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final player = players.single;
        expect(player.playing, isTrue);

        // Normal-mode horizontal drag scrubs and seeks on release.
        await player.seek(const Duration(seconds: 20));
        await tester.pump();
        final seek = await tester.startGesture(const Offset(100, 320));
        await seek.moveBy(const Offset(30, 0));
        await seek.moveBy(const Offset(80, 0));
        await tester.pump();
        expect(find.textContaining(' / 02:00'), findsOneWidget);
        await seek.up();
        await tester.pumpAndSettle();
        expect(player.seeks, 2);
        expect(player.position, greaterThan(const Duration(seconds: 20)));

        // Long-press uses configured 2.5x speed and locks when sliding upward.
        final lp = await tester.startGesture(const Offset(180, 360));
        await tester.pump(const Duration(milliseconds: 650));
        expect(player.rate, 2.5);
        await lp.moveBy(const Offset(0, -80));
        await tester.pump();
        expect(find.textContaining('松手锁定'), findsOneWidget);
        await lp.up();
        await tester.pumpAndSettle();
        expect(player.rate, 2.5);
        expect(find.textContaining('已锁定'), findsOneWidget);

        // Tapping locked chip unlocks speed back to 1.0x.
        await tester.tap(find.textContaining('已锁定'));
        await tester.pumpAndSettle();
        expect(player.rate, 1.0);

        // Double-tap configured to playPause pauses video without hiding controls.
        await tester.tapAt(const Offset(180, 320));
        await tester.pump(const Duration(milliseconds: 40));
        await tester.tapAt(const Offset(180, 320));
        await tester.pumpAndSettle();
        expect(player.playing, isFalse);
        expect(find.byTooltip('竖屏设置'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'long-press like triggers one-click triple and updates like/coin/fav state',
      (tester) async {
        _loginAccount(AccountType.main, mid: 123);
        final accountService = Get.put(AccountService())..isLogin.value = true;
        addTearDown(() => accountService.isLogin.value = false);

        customHandler = (options) {
          if (options.path.contains(Api.ugcTriple)) {
            return {
              'code': 0,
              'data': {
                'like': true,
                'coin': true,
                'fav': true,
                'multiply': 2,
              },
            };
          }
          return {'code': -400, 'message': 'unused'};
        };

        final players = <_StubPlayer>[];
        addTearDown(() async {
          for (final p in players) {
            await p.events.close();
          }
        });
        final controller = _StubFeedController();
        addTearDown(controller.onClose);

        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: ShortVideoItem(
                item: _rcmdItem(9, like: 10),
                controller: controller,
                active: true,
                preload: false,
                muted: false,
                onToggleMuted: () {},
                onRefresh: () {},
                onNext: () {},
                playerFactory: () async {
                  final p = _StubPlayer();
                  players.add(p);
                  return (player: p, video: null);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.longPress(find.byIcon(Icons.thumb_up_alt_outlined));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 3));

        expect(
          recordedRequests.any((r) => r.path.contains(Api.ugcTriple)),
          isTrue,
        );
        expect(find.byIcon(Icons.thumb_up_alt), findsOneWidget);
        expect(find.byIcon(Icons.monetization_on_rounded), findsOneWidget);
        expect(find.byIcon(Icons.star_rounded), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('showShortVideoFavSheet selects multiple folders and submits exact diff', (
      tester,
    ) async {
      String? submittedAdd;
      String? submittedDel;
      bool? sheetResult;

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  sheetResult = await showShortVideoFavSheet(
                    context: context,
                    aid: 555,
                    loadFolders: ({required mid, required rid}) async => Success(
                      FavFolderData(
                        list: [
                          FavFolderInfo(
                            id: 10,
                            title: '默认收藏夹',
                            favState: 1,
                            mediaCount: 5,
                            attr: 0,
                          ),
                          FavFolderInfo(
                            id: 20,
                            title: '稍后学习',
                            favState: 0,
                            mediaCount: 12,
                            attr: 1,
                          ),
                        ],
                      ),
                    ),
                    submitFav: ({required resources, addIds, delIds}) async {
                      submittedAdd = addIds;
                      submittedDel = delIds;
                      return const Success(null);
                    },
                  );
                },
                child: const Text('打开收藏夹'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开收藏夹'));
      await tester.pumpAndSettle();
      expect(find.text('默认收藏夹'), findsOneWidget);
      expect(find.text('稍后学习'), findsOneWidget);

      // Uncheck folder 10, check folder 20.
      await tester.tap(find.text('默认收藏夹'));
      await tester.tap(find.text('稍后学习'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('确认收藏（已选 1 个）'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      expect(submittedAdd, '20');
      expect(submittedDel, '10');
      expect(sheetResult, isTrue);
    });

    testWidgets('showShortVideoDetailSheet shows parts and seasons and returns chosen action', (
      tester,
    ) async {
      ShortVideoDetailAction? action;
      final detail = VideoDetailData(
        title: '多P合集测试',
        desc: '这是完整的视频简介文本',
        pubdate: 1700000000,
        pages: [
          Part(cid: 101, page: 1, part: '第一部分', duration: 90),
          Part(cid: 102, page: 2, part: '第二部分', duration: 120),
        ],
        ugcSeason: UgcSeason(
          id: 1,
          title: '系列合集',
          sections: [
            SectionItem(
              episodes: [
                EpisodeItem(
                  aid: 801,
                  cid: 8010,
                  bvid: IdUtils.av2bv(801),
                  title: '合集第1集',
                  arc: Arc(duration: 60),
                ),
                EpisodeItem(
                  aid: 802,
                  cid: 8020,
                  bvid: IdUtils.av2bv(802),
                  title: '合集第2集',
                  arc: Arc(duration: 75),
                ),
              ],
            ),
          ],
        ),
      );

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  action = await showShortVideoDetailSheet(
                    context: context,
                    title: '多P合集测试',
                    bvid: IdUtils.av2bv(1),
                    currentCid: 101,
                    viewCount: 1234,
                    likeCount: 56,
                    coinCount: 7,
                    favoriteCount: 8,
                    detail: detail,
                  );
                },
                child: const Text('打开简介选集'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开简介选集'));
      await tester.pumpAndSettle();
      expect(find.text('这是完整的视频简介文本'), findsOneWidget);
      expect(find.text('第二部分'), findsOneWidget);
      await tester.tap(find.text('第二部分'));
      await tester.pumpAndSettle();
      expect(action, isA<SelectPartAction>());
      expect((action! as SelectPartAction).part.cid, 102);

      // Reopen and pick a season episode.
      await tester.tap(find.text('打开简介选集'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('合集第2集'));
      await tester.tap(find.text('合集第2集'));
      await tester.pumpAndSettle();
      expect(action, isA<SelectEpisodeAction>());
      expect((action! as SelectEpisodeAction).episode.aid, 802);
    });
  });

  group('Batch 4: Search, Danmaku & Recommendation polish', () {
    test('search feed matches UP name and relaxes multi-word mismatch', () async {
      final byAuthor = ShortVideoSearchFeed(
        '影视飓风',
        fetch: (_, _) async => Success(
          SearchVideoData(
            numResults: 2,
            list: [
              _searchVideo(1, '年度摄影器材总结', author: '影视飓风'),
              _searchVideo(2, '普通视频', author: '路人甲'),
            ],
          ),
        ),
      );
      expect((await byAuthor.load()).map((v) => v.aid), [1]);

      final multiWord = ShortVideoSearchFeed(
        '苹果 评测',
        fetch: (_, _) async => Success(
          SearchVideoData(
            numResults: 2,
            list: [
              _searchVideo(10, 'iPhone 深度评测'),
              _searchVideo(11, '香蕉牛奶教程'),
            ],
          ),
        ),
      );
      expect((await multiWord.load()).map((v) => v.aid), [10]);
    });

    testWidgets('search sheet records history, offers sort chips and exit-search button', (
      tester,
    ) async {
      var exited = false;
      ShortVideoLaunch? launched;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  launched = await showModalBottomSheet<ShortVideoLaunch>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ShortVideoSearchSheet(
                      inSearchFeed: true,
                      onExitSearch: () => exited = true,
                      feedFactory: (q) => ShortVideoSearchFeed(
                        q,
                        fetch: (_, _) async => Success(
                          SearchVideoData(
                            numResults: 1,
                            list: [_searchVideo(1, q)],
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('打开搜索弹窗'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开搜索弹窗'));
      await tester.pumpAndSettle();
      expect(find.text('返回推荐'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '综合排序'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '最多播放'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '最新发布'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '数码');
      await tester.pump();
      await tester.tap(find.text('搜索并播放'));
      await tester.pumpAndSettle();
      expect(launched?.item.aid, 1);

      final saved = GStorage.localCache.get(
        LocalCacheKey.shortVideoSearchHistory,
      );
      expect(saved, ['数码']);

      // Reopen sheet -> shows recent search chip and exit-search triggers callback.
      await tester.tap(find.text('打开搜索弹窗'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ActionChip, '数码'), findsOneWidget);
      await tester.tap(find.text('返回推荐'));
      await tester.pumpAndSettle();
      expect(exited, isTrue);
    });

    testWidgets(
      'ShortVideoDanmaku prefetches next segment, retries failed segment after cooldown and filters rules',
      (tester) async {
        final pos = ValueNotifier<Duration>(const Duration(seconds: 5));
        addTearDown(pos.dispose);
        final local = ValueNotifier<ShortVideoLocalDanmaku?>(null);
        addTearDown(local.dispose);
        var currentTime = DateTime(2026, 12, 12, 12);
        final requestedSegs = <int>[];
        var failSeg1 = true;

        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: SizedBox(
                width: 360,
                height: 400,
                child: ShortVideoDanmaku(
                  cid: 12345,
                  position: pos,
                  playing: true,
                  rate: 1,
                  minWeight: 3,
                  filter: RuleFilter(['屏蔽词'], const [], const []),
                  blockTypes: const {5},
                  localDanmaku: local,
                  now: () => currentTime,
                  loader: ({required cid, required segmentIndex, type = 1}) async {
                    requestedSegs.add(segmentIndex);
                    if (segmentIndex == 1 && failSeg1) {
                      failSeg1 = false;
                      return const Error('timeout');
                    }
                    return Success(
                      DmSegMobileReply(
                        elems: [
                          DanmakuElem(
                            progress: 10000,
                            mode: 1,
                            weight: 5,
                            content: '正常弹幕',
                            color: 0xffffff,
                          ),
                          DanmakuElem(
                            progress: 10000,
                            mode: 1,
                            weight: 5,
                            content: '包含屏蔽词的弹幕',
                            color: 0xffffff,
                          ),
                          DanmakuElem(
                            progress: 10000,
                            mode: 1,
                            weight: 1,
                            content: '低权重弹幕',
                            color: 0xffffff,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(requestedSegs, [1]);

        // Within 15s cooldown -> does NOT retry segment 1 yet.
        currentTime = currentTime.add(const Duration(seconds: 5));
        pos.value = const Duration(seconds: 6);
        await tester.pump();
        expect(requestedSegs, [1]);

        // After 15s cooldown -> retries segment 1 and succeeds.
        currentTime = currentTime.add(const Duration(seconds: 15));
        pos.value = const Duration(seconds: 10);
        await tester.pump();
        expect(requestedSegs, [1, 1]);

        // 30s before 6-min boundary (330s) -> prefetches segment 2.
        pos.value = const Duration(seconds: 335);
        await tester.pump();
        expect(requestedSegs, [1, 1, 2]);

        // Local sent danmaku displays immediately without exception.
        local.value = (text: '我发的弹幕', mode: 1, color: 0xffffff, seq: 1);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    test(
      'recommendation controller applies global filters, whitelist, exitSearch and 8-batch vertical fill',
      () async {
        GlobalData().blackMids = {200, 300};
        GlobalData().whitelistMids = {300: '白名单豁免'};
        RecommendFilter.rcmdRegExp = [RegExp('标题党')];
        RecommendFilter.enableFilter = true;

        var calls = 0;
        final controller = ShortVideoController(
          storage: _MemoryStorage(),
          preferences: const ShortVideoPreferences(onlyVertical: true),
          metadataLoader: (idx) async {
            calls++;
            if (idx == 0) {
              return Success([
                _rcmdItem(1, mid: 200, title: '黑名单UP'),
                _rcmdItem(2, mid: 300, title: '白名单豁免UP'),
                _rcmdItem(3, mid: 400, title: '这是标题党视频'),
                _rcmdItem(4, mid: 401, title: '横屏视频', vertical: false),
              ]);
            }
            // Return 1 sparse vertical video per batch so >3 batches are fetched up to 8.
            return Success([
              _rcmdItem(100 + idx, mid: 500 + idx, vertical: true),
              _rcmdItem(200 + idx, mid: 600 + idx, vertical: false),
            ]);
          },
        );
        addTearDown(controller.onClose);

        await controller.refreshFeed();
        expect(controller.items.map((v) => v.aid), [2]);

        await controller.loadMore();
        // Should fetch up to 8 batches when vertical videos are sparse!
        expect(calls, greaterThan(4));
        expect(controller.items.any((v) => v.aid == 1), isFalse);
        expect(controller.items.any((v) => v.aid == 3), isFalse);
        expect(controller.items.length, greaterThan(5));

        // Entering search then calling exitSearch restores recommendation feed.
        final feed = ShortVideoSearchFeed(
          '测试',
          fetch: (_, _) async => Success(
            SearchVideoData(numResults: 1, list: [_searchVideo(999, '测试')]),
          ),
        );
        final searchItems = await feed.load();
        controller.startFrom(
          ShortVideoLaunch(
            item: searchItems.first,
            searchFeed: feed,
            searchItems: searchItems,
          ),
        );
        expect(controller.isSearchFeed, isTrue);
        await controller.exitSearch();
        expect(controller.isSearchFeed, isFalse);
        expect(controller.items, isNotEmpty);
      },
    );
  });
}
