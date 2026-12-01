import 'package:THLRedLook/models/drama/drama.dart';

class PlaybackRoute {
  const PlaybackRoute({
    required this.index,
    this.key = '',
    this.name = '',
    this.host = '',
    this.quality = 0,
    this.expiresAt = 0,
  });

  final int index;
  final String key;
  final String name;
  final String host;
  final int quality;
  final int expiresAt;
  bool get expired =>
      expiresAt > 0 && expiresAt <= DateTime.now().millisecondsSinceEpoch;
  String get title => name.isEmpty || name == 'flag' ? '线路 ${index + 1}' : name;

  factory PlaybackRoute.fromJson(Map<String, dynamic> json) => PlaybackRoute(
    index: intValue(json['index']),
    key: json['key']?.toString() ?? '',
    name: json['name']?.toString().trim() ?? '',
    host: json['host']?.toString() ?? '',
    quality: intValue(json['quality']),
    expiresAt: intValue(json['expiresAt']),
  );
}
