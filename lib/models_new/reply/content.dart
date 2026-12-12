import 'package:PiliPlus/models_new/reply/picture.dart';

class ReplyContent {
  String? message;
  List<dynamic>? members;
  Map? jumpUrl;
  int? maxLine;
  List<ReplyPicture>? pictures;
  double? pictureScale;
  Map<String, ({String url, double size})>? emotes;

  ReplyContent({
    this.message,
    this.members,
    this.jumpUrl,
    this.maxLine,
    this.pictures,
    this.pictureScale,
    this.emotes,
  });

  factory ReplyContent.fromJson(Map<String, dynamic> json) {
    Map<String, ({String url, double size})>? emotes;
    if (json['emote'] case final Map rawEmotes when rawEmotes.isNotEmpty) {
      emotes = {};
      for (final entry in rawEmotes.entries) {
        if (entry.key is String && entry.value is Map) {
          final map = entry.value as Map;
          final url = (map['gif_url'] ?? map['url']) as String?;
          if (url != null && url.isNotEmpty) {
            final meta = map['meta'];
            final rawSize = meta is Map ? meta['size'] : map['size'];
            final size = rawSize is num && rawSize > 0
                ? rawSize.toDouble() * 20.0
                : 20.0;
            emotes[entry.key as String] = (url: url, size: size);
          }
        }
      }
      if (emotes.isEmpty) emotes = null;
    }
    return ReplyContent(
      message: json['message'] as String?,
      members: json['members'] as List<dynamic>?,
      jumpUrl: json['jump_url'],
      maxLine: json['max_line'] as int?,
      pictures: (json['pictures'] as List<dynamic>?)
          ?.map((e) => ReplyPicture.fromJson(e as Map<String, dynamic>))
          .toList(),
      pictureScale: (json['picture_scale'] as num?)?.toDouble(),
      emotes: emotes,
    );
  }
}
