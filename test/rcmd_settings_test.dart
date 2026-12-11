import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class PendingFeed extends RcmdController {
  final requests = <Completer<LoadingState<List<BaseRcmdVideoItemModel>>>>[];

  @override
  Future<LoadingState<List<BaseRcmdVideoItemModel>>> customGetData() {
    final request = Completer<LoadingState<List<BaseRcmdVideoItemModel>>>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('pili-rcmd-settings-');
    Hive.init(directory.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    Accounts.init();
  });
  setUp(() => GStorage.setting.clear());
  tearDownAll(() async {
    await Hive.close();
    await directory.delete(recursive: true);
  });

  test(
    'legacy source and mode indices migrate without changing their meaning',
    () async {
      for (final (index, expected) in [
        (0, [RcmdSource.app]),
        (1, [RcmdSource.web]),
        (2, [RcmdSource.desktop]),
      ]) {
        await GStorage.setting.clear();
        await GStorage.setting.put(SettingBoxKey.rcmdSource, index);
        expect(Pref.rcmdSources, expected);
      }
      for (final (index, expected) in [
        (0, [RcmdSource.app]),
        (1, [RcmdSource.web]),
        (2, [RcmdSource.app, RcmdSource.web]),
        (3, [RcmdSource.desktop]),
      ]) {
        await GStorage.setting.clear();
        await GStorage.setting.put(SettingBoxKey.rcmdMode, index);
        expect(Pref.rcmdSources, expected);
      }
    },
  );

  test(
    'switching sources invalidates an in-flight query and issues a fresh request',
    () async {
      final controller = PendingFeed();
      final first = controller.queryData();
      expect(controller.requests, hasLength(1));
      final reload = controller.switchSources([RcmdSource.desktop]);
      expect(controller.requests, hasLength(2));
      controller.requests.first.complete(const Success([]));
      controller.requests.last.complete(const Success([]));
      await Future.wait([first, reload]);
      expect(controller.isLoading, isFalse);
      expect(controller.loadingState.value, isA<Success>());
      controller.onClose();
    },
  );
}
