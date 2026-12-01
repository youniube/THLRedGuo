import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:THLRedLook/core/bridge/core_bridge.dart';
import 'package:THLRedLook/models/danmaku/danmaku_models.dart';
import 'package:THLRedLook/models/catalog/models.dart';
import 'package:THLRedLook/core/danmaku/external_danmaku_session.dart';

class DanmakuController extends ChangeNotifier {
  DanmakuController(
    this.repository, {
    required this.source,
    this.external,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AppRepository repository;
  final String source;
  final ExternalDanmakuSession? external;
  bool get usesExternal =>
      external?.settings.mode == 'external' ||
      external?.settings.mode != 'native' &&
          ((_plan?.danmakuId.isEmpty ?? true) ||
              external?.binding['manual'] == true);
  final DateTime Function() _now;
  final _pages = <int, DanmakuPage>{};
  final _failures = <int, DateTime>{};
  PlaybackPlan? _plan;
  int _generation = 0;
  int? _pendingStart;
  bool _closed = false;
  bool _enabled = true;
  bool _available = false;
  bool _foreground = true;
  bool _playing = false;
  bool _buffering = false;
  bool _seeking = false;
  int positionMs = 0;
  int screenMs = 0;
  int durationMs = 0;
  double rate = 1;
  int motionRevision = 0;
  int dataRevision = 0;
  int timelineRevision = 0;
  List<DanmakuItem> items = const [];
  DateTime? _anchorTime;
  int _anchorPosition = 0;
  double _anchorRate = 1;
  bool _anchorMoving = false;
  bool _hasSyncedScreenClock = false;
  double _screenMsExact = 0;

  int get effectiveScreenMs => _hasSyncedScreenClock ? screenMs : positionMs;

  bool get supported =>
      _plan != null &&
      !_plan!.offline &&
      _plan!.session.isNotEmpty &&
      (usesExternal
          ? external?.available == true
          : _plan!.danmakuId.isNotEmpty);
  bool get visible =>
      !_closed &&
      supported &&
      _enabled &&
      _available &&
      _foreground &&
      !_seeking &&
      durationMs > 0 &&
      positionMs < durationMs;
  bool get moving => visible && _playing && !_buffering;
  bool get loading => _pendingStart != null;
  bool get canRetry => visible && _failures.isNotEmpty;
  String get status {
    if (!_enabled) return '弹幕已关闭';
    if (_plan?.offline == true) return '本地播放不加载弹幕';
    if (usesExternal && external?.settings.configured == false) {
      return '请设置通用弹幕 API';
    }
    if (_plan != null && !supported) return '本集暂不支持弹幕';
    if (canRetry) return '弹幕暂不可用，可重试';
    if (loading && _pages.isEmpty) return '正在加载弹幕';
    if (_pages.isNotEmpty) {
      if (usesExternal && external!.status.isNotEmpty) return external!.status;
      return items.isEmpty ? '当前时段暂无弹幕' : '当前缓存 ${items.length} 条原站弹幕';
    }
    return '等待播放';
  }

  void setPlan(PlaybackPlan? plan) {
    if (_closed || identical(_plan, plan)) return;
    _cancel();
    _plan = plan;
    _pages.clear();
    _failures.clear();
    _rebuildItems();
    _seeking = false;
    _available = false;
    positionMs = durationMs = 0;
    _resetScreenClock(0, invalidateTimeline: true);
    _resetMotion();
    notifyListeners();
  }

  void setEnabled(bool enabled) {
    if (_closed || _enabled == enabled) return;
    _enabled = enabled;
    _cancel();
    if (enabled) _failures.clear();
    _resetScreenClock(positionMs, invalidateTimeline: true);
    _resetMotion();
    notifyListeners();
    _ensureWindow();
  }

  void update({
    required Duration position,
    required Duration duration,
    required double speed,
    required bool playing,
    required bool buffering,
    required bool foreground,
    required bool available,
    bool discontinuity = false,
  }) {
    if (_closed) return;
    final wasVisible = visible, wasMoving = moving;
    final previousRate = rate;
    final previousPositionMs = positionMs;
    final nextPosition = position.inMilliseconds.clamp(0, danmakuMaxDurationMs);
    final nextDuration = duration.inMilliseconds;
    final elapsed = _anchorTime == null
        ? 0
        : _now()
              .difference(_anchorTime!)
              .inMilliseconds
              .clamp(0, danmakuMaxDurationMs);
    final expected =
        _anchorPosition + (_anchorMoving ? elapsed * _anchorRate : 0);
    final drift = !_seeking && (nextPosition - expected).abs() > 600;
    final durationChanged = nextDuration != durationMs && durationMs > 0;
    final jumped =
        !_seeking &&
        (discontinuity ||
            nextPosition < positionMs ||
            nextPosition - positionMs > 2000);
    if (durationChanged) {
      _cancel();
      _pages.clear();
      _failures.clear();
      _rebuildItems();
    } else if (jumped) {
      _cancel();
    }
    if (!_seeking) {
      positionMs = nextPosition;
      if (durationChanged || jumped || !_hasSyncedScreenClock) {
        _resetScreenClock(nextPosition, invalidateTimeline: true);
      } else if (nextPosition > previousPositionMs) {
        final advanceRate = previousRate > 0 ? previousRate : 1.0;
        _screenMsExact += (nextPosition - previousPositionMs) / advanceRate;
        screenMs = _screenMsExact.round();
      }
    }
    durationMs = nextDuration > 0 && nextDuration <= danmakuMaxDurationMs
        ? nextDuration
        : 0;
    rate = speed.isFinite && speed > 0 ? speed : 1;
    _playing = playing;
    _buffering = buffering;
    _foreground = foreground;
    _available = available;
    if (wasVisible && !visible) {
      _cancel();
      timelineRevision++;
    }
    if (drift ||
        jumped ||
        durationChanged ||
        wasVisible != visible ||
        wasMoving != moving) {
      _resetMotion();
    }
    notifyListeners();
    _ensureWindow();
  }

  void beginSeek() {
    if (_closed) return;
    _cancel();
    _seeking = true;
    timelineRevision++;
    _resetMotion();
    notifyListeners();
  }

  void endSeek(Duration position) {
    if (_closed) return;
    _seeking = false;
    positionMs = position.inMilliseconds.clamp(0, danmakuMaxDurationMs);
    _resetScreenClock(positionMs, invalidateTimeline: true);
    _resetMotion();
    notifyListeners();
    _ensureWindow();
  }

  void retry() {
    if (_closed || !visible) return;
    _failures.clear();
    _ensureWindow();
    notifyListeners();
  }

  void reload() {
    if (_closed) return;
    _cancel();
    _pages.clear();
    _failures.clear();
    _rebuildItems();
    timelineRevision++;
    _resetMotion();
    notifyListeners();
    _ensureWindow();
  }

  void _resetScreenClock(int baseMs, {bool invalidateTimeline = false}) {
    _hasSyncedScreenClock = true;
    _screenMsExact = baseMs.toDouble();
    screenMs = baseMs;
    if (invalidateTimeline) {
      timelineRevision++;
    }
  }

  void _resetMotion() {
    motionRevision++;
    _anchorTime = _now();
    _anchorPosition = positionMs;
    _anchorRate = rate;
    _anchorMoving = moving;
  }

  void _cancel() {
    _generation++;
    if (_pendingStart != null) {
      _pendingStart = null;
      unawaited(repository.cancelDanmaku().catchError((Object _) {}));
    }
  }

  DanmakuPage? _covering(int position) {
    DanmakuPage? found;
    for (final page in _pages.values) {
      if (page.startMs <= position &&
          position < page.nextMs &&
          (found == null || page.startMs > found.startMs)) {
        found = page;
      }
    }
    return found;
  }

  void _ensureWindow() {
    if (!visible || _buffering || _pendingStart != null) return;
    final page = _covering(positionMs);
    var start = positionMs ~/ danmakuWindowMs * danmakuWindowMs;
    if (page == null && _pages.containsKey(start)) start = positionMs;
    if (page != null) {
      if (!moving ||
          positionMs < page.nextMs - danmakuLifetimeMs ||
          page.nextMs >= durationMs ||
          _covering(page.nextMs) != null) {
        return;
      }
      start = page.nextMs;
    }
    final retryAt = _failures[start];
    if (retryAt != null && _now().isBefore(retryAt)) return;
    unawaited(_load(start));
  }

  Future<void> _load(int start) async {
    final ticket = _generation;
    final plan = _plan!;
    final duration = durationMs;
    final useExternal = usesExternal;
    final identity = useExternal ? external!.identity : plan.danmakuId;
    _pendingStart = start;
    notifyListeners();
    try {
      final page = useExternal
          ? await external!.page(start, duration)
          : await _nativePage(plan, start, duration);
      if (_closed || ticket != _generation) return;
      if (page.episodeId != identity ||
          page.startMs != start ||
          page.nextMs <= start ||
          page.nextMs > duration ||
          page.items.length > 90 ||
          page.items.any(
            (item) => item.timeMs < start || item.timeMs >= page.nextMs,
          )) {
        throw const FormatException('弹幕时间范围无效');
      }
      _pages[start] = page;
      _failures.remove(start);
      final nearest = _pages.keys.toList()
        ..sort(
          (a, b) => (a - positionMs).abs().compareTo((b - positionMs).abs()),
        );
      for (final key in nearest.skip(6)) {
        _pages.remove(key);
      }
      _rebuildItems();
    } catch (_) {
      if (_closed || ticket != _generation) return;
      _failures[start] = _now().add(const Duration(seconds: 15));
      while (_failures.length > 8) {
        _failures.remove(_failures.keys.first);
      }
    } finally {
      if (!_closed && ticket == _generation) {
        _pendingStart = null;
        notifyListeners();
        _ensureWindow();
      }
    }
  }

  void _rebuildItems() {
    final unique = <String, DanmakuItem>{};
    final pages = _pages.values.toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    for (final page in pages) {
      for (final item in page.items) {
        unique.putIfAbsent(item.id, () => item);
      }
    }
    final sorted = unique.values.toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    items = List.unmodifiable(sorted);
    dataRevision++;
  }

  Future<DanmakuPage> _nativePage(
    PlaybackPlan plan,
    int start,
    int duration,
  ) async {
    final offset = external?.offsetMs ?? 0;
    final end = (start + danmakuWindowMs).clamp(0, duration);
    if (end <= offset || start - offset >= duration) {
      return DanmakuPage(
        episodeId: plan.danmakuId,
        startMs: start,
        nextMs: end,
        items: const [],
      );
    }
    final raw = await repository.danmaku(
      plan,
      source: source,
      startMs: (start - offset).clamp(0, duration - 1),
      durationMs: duration,
    );
    if (raw.episodeId != plan.danmakuId) throw const FormatException('弹幕分集不符');
    final next = (raw.nextMs + offset).clamp(start + 1, end);
    return DanmakuPage(
      episodeId: plan.danmakuId,
      startMs: start,
      nextMs: next,
      items: [
        for (final item in raw.items)
          if (item.timeMs + offset >= start && item.timeMs + offset < next)
            DanmakuItem(
              id: item.id,
              text: item.text,
              timeMs: item.timeMs + offset,
              color: item.color,
              mode: item.mode,
            ),
      ],
    );
  }

  @override
  void dispose() {
    _closed = true;
    _cancel();
    super.dispose();
  }
}
