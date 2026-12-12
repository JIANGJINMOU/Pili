import 'dart:io' show Platform;

import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

typedef ShortVideoPlayerHandle = ({Player player, VideoController? video});
typedef ShortVideoPlayerFactory = Future<ShortVideoPlayerHandle> Function();

/// Keep native creation together; lifecycle/pause decisions belong to the page.
Future<ShortVideoPlayerHandle> createShortVideoPlayer() async {
  final options = <String, String>{};
  var enableHA = true;
  String? hwdec;
  try {
    options['video-sync'] = Pref.videoSync;
    if (Platform.isAndroid) {
      options['ao'] = Pref.audioOutput;
    }
    final autosync = Pref.autosync;
    if (autosync != '0') {
      options['autosync'] = autosync;
    }
    enableHA = Pref.enableHA;
    if (enableHA) {
      hwdec = Pref.hardwareDecoding;
    }
  } catch (_) {
    // Allow isolated tests without opened settings box to use defaults.
  }

  final player = await Player.create(
    configuration: PlayerConfiguration(
      logLevel: kDebugMode ? MPVLogLevel.warn : MPVLogLevel.error,
      options: options,
    ),
  );
  try {
    final video = await VideoController.create(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: enableHA,
        hwdec: hwdec,
        androidAttachSurfaceAfterVideoParameters: false,
      ),
    );
    return (player: player, video: video);
  } catch (_) {
    await player.dispose();
    rethrow;
  }
}
