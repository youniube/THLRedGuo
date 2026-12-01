import 'package:THLRedLook/models/drama/drama.dart';
import 'package:THLRedLook/models/player/playback_route.dart';

export 'package:THLRedLook/models/player/playback_route.dart';

class PlaybackPlan {
  const PlaybackPlan({
    required this.url,
    this.headers = const {},
    this.decryptionKey = '',
    this.mediaBytes = 0,
    this.quality = 0,
    this.qualities = const [],
    this.session = '',
    this.danmakuId = '',
    this.prefetchedBytes = 0,
    this.expiresAt = 0,
    this.routeIndex = 0,
    this.routeCount = 1,
    this.routes = const [],
    this.alternativesAvailable,
    this.local = false,
    this.onlineCache = false,
  });

  final String url;
  final Map<String, String> headers;
  final String decryptionKey;
  final int mediaBytes;
  final int quality;
  final List<int> qualities;
  final String session;
  final String danmakuId;
  final int prefetchedBytes;
  final int expiresAt;
  final int routeIndex;
  final int routeCount;
  final List<PlaybackRoute> routes;
  final bool? alternativesAvailable;
  final bool local;
  final bool onlineCache;
  bool get offline => local && !onlineCache;
  bool get hasAlternative =>
      session.isNotEmpty &&
      (alternativesAvailable ?? routeIndex + 1 < routeCount);

  factory PlaybackPlan.fromJson(Map<String, dynamic> json) => PlaybackPlan(
    url: json['url'] as String? ?? '',
    local: json['local'] == true,
    onlineCache: json['onlineCache'] == true,
    headers: (json['headers'] as Map? ?? {}).map(
      (key, value) => MapEntry(key.toString(), value.toString()),
    ),
    decryptionKey: json['decryptionKey'] as String? ?? '',
    mediaBytes: intValue(json['mediaBytes']),
    quality: intValue(json['quality']),
    qualities: (json['qualities'] as List? ?? []).map(intValue).toSet().toList()
      ..sort((a, b) => b.compareTo(a)),
    session: json['session'] as String? ?? '',
    danmakuId: json['danmakuId'] as String? ?? '',
    prefetchedBytes: intValue(json['prefetchedBytes']),
    expiresAt: intValue(json['expiresAt']),
    routeIndex: intValue(json['routeIndex']),
    routeCount: intValue(json['routeCount']) > 0
        ? intValue(json['routeCount'])
        : 1,
    routes: [
      for (final route
          in (json['routes'] as List? ?? const []).whereType<Map>())
        PlaybackRoute.fromJson(Map<String, dynamic>.from(route)),
    ],
    alternativesAvailable: json['hasAlternative'] as bool?,
  );
}
