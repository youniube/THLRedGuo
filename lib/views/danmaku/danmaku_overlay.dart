import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:THLRedLook/utils/theme/app_colors.dart';
import 'package:THLRedLook/utils/emoji/emoji_helper.dart';
import 'package:THLRedLook/core/danmaku/danmaku_controller.dart';
import 'package:THLRedLook/models/danmaku/danmaku_models.dart';

class DanmakuFlight {
  const DanmakuFlight(
    this.item,
    this.text,
    this.lane,
    this.width,
    this.durationMs,
  );
  final DanmakuItem item;
  final String text;
  final int lane;
  final double width;
  final int durationMs;
}

int calculateDanmakuLifetimeMs(DanmakuItem item) {
  final hash = item.id.hashCode.abs();
  final factor = (hash % 1000) / 1000.0;
  final offset = ((factor - 0.5) * 3000).round();
  return (8000 + offset).clamp(6500, 9800);
}

String _formatDanmakuText(String raw) {
  final emojified = EmojiHelper.emojify(raw);
  final runes = emojified.runes;
  return String.fromCharCodes(runes.take(100)) +
      (runes.length > 100 ? '…' : '');
}

List<DanmakuFlight> planDanmaku(
  List<DanmakuItem> items, {
  required double width,
  required int rows,
  required double Function(String) measure,
  int? totalRows,
  DanmakuStyle style = const DanmakuStyle(),
  double speed = 1.0,
}) {
  if (!width.isFinite || width <= 0 || (totalRows ?? rows) < 1) return const [];
  final effectiveSpeed = speed.isFinite && speed > 0 ? speed : 1.0;
  final laneCount = (totalRows ?? rows).clamp(1, 16);
  final bottomRows =
      style.bottom &&
          (totalRows != null ||
              items.any(
                (item) =>
                    item.mode == DanmakuMode.bottom && style.accepts(item),
              ))
      ? math.min(2, laneCount)
      : 0;
  final regularRows = math.min(
    rows.clamp(0, laneCount),
    laneCount - bottomRows,
  );
  final (gapSize, capacity) = _densityLimits(style.density);
  final lanes = List<DanmakuFlight?>.filled(laneCount, null);
  final sorted = items.toList()..sort((a, b) => a.timeMs.compareTo(b.timeMs));
  final seen = <String>{};
  final flights = <DanmakuFlight>[];

  for (final item in sorted) {
    if (item.id.isEmpty ||
        item.text.trim().isEmpty ||
        item.timeMs < 0 ||
        !style.accepts(item) ||
        !seen.add(item.id)) {
      continue;
    }
    if (flights
            .where(
              (flight) =>
                  (item.timeMs - flight.item.timeMs) / effectiveSpeed <
                  flight.durationMs,
            )
            .length >=
        capacity) {
      continue;
    }
    final text = _formatDanmakuText(item.text);
    final measured = measure(text);
    if (!measured.isFinite || measured <= 0) continue;
    final size = measured.ceilToDouble() + 8;
    final durationMs = _flightDuration(item, style);

    int bestLane = -1;
    double maxSafetyMargin = -1;

    final candidates = item.mode == DanmakuMode.bottom
        ? List.generate(bottomRows, (index) => laneCount - index - 1)
        : List.generate(regularRows, (index) => index);
    for (final l in candidates) {
      final prev = lanes[l];
      if (prev == null) {
        bestLane = l;
        break;
      }
      final gap = ((item.timeMs - prev.item.timeMs) / effectiveSpeed).round();
      if (gap >= prev.durationMs) {
        bestLane = l;
        break;
      }
      if (item.mode != DanmakuMode.scroll ||
          prev.item.mode != DanmakuMode.scroll) {
        continue;
      }
      final margin = _laneSafetyMargin(
        width: width,
        prevWidth: prev.width,
        prevDurationMs: prev.durationMs,
        currWidth: size,
        currDurationMs: durationMs,
        gapMs: gap,
        minimumGap: gapSize,
      );
      if (margin != null && margin > maxSafetyMargin) {
        maxSafetyMargin = margin;
        bestLane = l;
      }
    }

    if (bestLane < 0) continue;

    final flight = DanmakuFlight(item, text, bestLane, size, durationMs);
    lanes[bestLane] = flight;
    flights.add(flight);
  }
  return flights;
}

(double, int) _densityLimits(DanmakuDensity density) => switch (density) {
  DanmakuDensity.low => (64.0, 12),
  DanmakuDensity.medium => (28.0, 40),
  DanmakuDensity.high => (16.0, 60),
};

int _flightDuration(DanmakuItem item, DanmakuStyle style) =>
    item.mode == DanmakuMode.scroll
    ? (calculateDanmakuLifetimeMs(item) / style.speed.clamp(.5, 2)).round()
    : 4000;

double? _laneSafetyMargin({
  required double width,
  required double prevWidth,
  required int prevDurationMs,
  required double currWidth,
  required int currDurationMs,
  required int gapMs,
  required double minimumGap,
}) {
  if (gapMs <= 0) return null;
  final entryClearance =
      (width + prevWidth) / prevDurationMs * gapMs - prevWidth;
  final exitClearance =
      width - (width + currWidth) / currDurationMs * (prevDurationMs - gapMs);
  final margin = math.min(entryClearance, exitClearance);
  return margin >= minimumGap ? margin : null;
}

TextStyle danmakuTextStyle(
  DanmakuStyle settings,
  double fontSize, {
  int itemColor = 0xffffff,
}) {
  final opacity = settings.opacity.clamp(.1, 1.0);
  return EmojiHelper.withEmojiFont(
    TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.2,
      color: Color(
        0xff000000 | (settings.useOriginalColor ? itemColor : settings.color),
      ).withValues(alpha: opacity),
      shadows: [
        if (settings.outline)
          for (final offset in const [
            Offset(1, 0),
            Offset(-1, 0),
            Offset(0, 1),
            Offset(0, -1),
          ])
            Shadow(
              color: AppColors.black.withValues(alpha: opacity),
              offset: offset,
            ),
        if (settings.shadow)
          Shadow(
            color: AppColors.black.withValues(alpha: opacity * .85),
            blurRadius: 3,
            offset: const Offset(1, 1),
          ),
      ],
    ),
  );
}

class DanmakuOverlay extends StatefulWidget {
  const DanmakuOverlay({
    super.key,
    required this.controller,
    required this.aspectRatio,
    this.style = const DanmakuStyle(),
  });
  final DanmakuController controller;
  final double aspectRatio;
  final DanmakuStyle style;

  @override
  State<DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _ActiveFlight {
  const _ActiveFlight({required this.flight, required this.spawnScreenMs});

  final DanmakuFlight flight;
  final int spawnScreenMs;
}

class _DanmakuOverlayState extends State<DanmakuOverlay> {
  DanmakuController? _controller;
  int _timelineRevision = -1;
  int _lastPositionMs = -1;
  double _lastWidth = -1;
  int _lastRows = -1;
  int _lastTotalRows = -1;
  double _lastFontSize = -1;
  DanmakuStyle? _lastStyle;
  TextScaler? _lastScaler;
  final Map<String, _ActiveFlight> _active = {};
  final Set<String> _retiredIds = {};

  void _resetSchedule() {
    _active.clear();
    _retiredIds.clear();
  }

  double _measureText(String text, TextStyle style, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final measured = painter.width;
    painter.dispose();
    return measured;
  }

  void _syncActiveFlights({
    required DanmakuController controller,
    required double width,
    required int rows,
    required int totalRows,
    required double fontSize,
    required TextStyle style,
    required TextScaler scaler,
  }) {
    if (!identical(_controller, controller) ||
        _timelineRevision != controller.timelineRevision ||
        controller.positionMs < _lastPositionMs ||
        _lastWidth != width ||
        _lastRows != rows ||
        _lastTotalRows != totalRows ||
        _lastFontSize != fontSize ||
        _lastStyle != widget.style ||
        _lastScaler != scaler) {
      _controller = controller;
      _timelineRevision = controller.timelineRevision;
      _lastWidth = width;
      _lastRows = rows;
      _lastTotalRows = totalRows;
      _lastFontSize = fontSize;
      _lastStyle = widget.style;
      _lastScaler = scaler;
      _resetSchedule();
    }
    _lastPositionMs = controller.positionMs;

    final screenMs = controller.effectiveScreenMs;
    _active.removeWhere((id, entry) {
      if (screenMs >= entry.spawnScreenMs + entry.flight.durationMs) {
        _retiredIds.add(id);
        return true;
      }
      return false;
    });

    final validIds = controller.items.map((item) => item.id).toSet();
    _retiredIds.removeWhere((id) => !validIds.contains(id));

    final speed = controller.rate.isFinite && controller.rate > 0
        ? controller.rate
        : 1.0;
    final bottomRows = widget.style.bottom ? math.min(2, totalRows) : 0;
    final regularRows = math.min(rows, totalRows - bottomRows);
    final (gapSize, capacity) = _densityLimits(widget.style.density);
    final maxConcurrent = math.min(capacity, width > 800 ? 18 : 30);

    for (final item in controller.items) {
      if (item.id.isEmpty ||
          item.text.trim().isEmpty ||
          item.timeMs < 0 ||
          item.timeMs > controller.positionMs ||
          !widget.style.accepts(item) ||
          _active.containsKey(item.id) ||
          _retiredIds.contains(item.id)) {
        continue;
      }

      final elapsedOffsetMs = ((controller.positionMs - item.timeMs) / speed)
          .round();
      final durationMs = _flightDuration(item, widget.style);
      if (elapsedOffsetMs >= durationMs || _active.length >= maxConcurrent) {
        _retiredIds.add(item.id);
        continue;
      }

      final text = _formatDanmakuText(item.text);
      final size = _measureText(text, style, scaler).ceilToDouble() + 8;
      final spawnScreenMs = screenMs - elapsedOffsetMs;

      final laneLatest = List<_ActiveFlight?>.filled(totalRows, null);
      for (final active in _active.values) {
        final lane = active.flight.lane;
        final current = laneLatest[lane];
        if (current == null || active.spawnScreenMs > current.spawnScreenMs) {
          laneLatest[lane] = active;
        }
      }

      int bestLane = -1;
      double maxSafetyMargin = -1;
      final candidates = item.mode == DanmakuMode.bottom
          ? List.generate(bottomRows, (index) => totalRows - index - 1)
          : List.generate(regularRows, (index) => index);
      for (final l in candidates) {
        final prev = laneLatest[l];
        if (prev == null) {
          bestLane = l;
          break;
        }
        final gapMs = spawnScreenMs - prev.spawnScreenMs;
        if (gapMs >= prev.flight.durationMs) {
          bestLane = l;
          break;
        }
        if (item.mode != DanmakuMode.scroll ||
            prev.flight.item.mode != DanmakuMode.scroll) {
          continue;
        }
        final margin = _laneSafetyMargin(
          width: width,
          prevWidth: prev.flight.width,
          prevDurationMs: prev.flight.durationMs,
          currWidth: size,
          currDurationMs: durationMs,
          gapMs: gapMs,
          minimumGap: gapSize,
        );
        if (margin != null && margin > maxSafetyMargin) {
          maxSafetyMargin = margin;
          bestLane = l;
        }
      }

      if (bestLane < 0) {
        _retiredIds.add(item.id);
        continue;
      }

      _active[item.id] = _ActiveFlight(
        flight: DanmakuFlight(item, text, bestLane, size, durationMs),
        spawnScreenMs: spawnScreenMs,
      );
    }
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.hasBoundedWidth ||
              !constraints.hasBoundedHeight ||
              constraints.maxWidth <= 0 ||
              constraints.maxHeight <= 0) {
            _resetSchedule();
            return const SizedBox.shrink();
          }
          final aspect = widget.aspectRatio.isFinite && widget.aspectRatio > 0
              ? widget.aspectRatio
              : 16 / 9;
          final width = math.min(
            constraints.maxWidth,
            constraints.maxHeight * aspect,
          );
          final height = math.min(
            constraints.maxHeight,
            constraints.maxWidth / aspect,
          );
          final baseFontSize = width < 600 ? 16.0 : 20.0;
          final fontSize = baseFontSize * widget.style.fontSizeScale;
          final scaler = MediaQuery.textScalerOf(context);
          final rowHeight = scaler.scale(fontSize) * 1.5;
          final bottomInset = widget.style.subtitleSafe ? height * .12 : 8.0;
          final totalRows = ((height - bottomInset - 8) / rowHeight)
              .floor()
              .clamp(0, 16);
          final rows = math.min(
            totalRows,
            ((height * widget.style.displayArea - 8) / rowHeight).floor().clamp(
              0,
              16,
            ),
          );
          final style = danmakuTextStyle(widget.style, fontSize);
          return Center(
            child: SizedBox(
              width: width,
              height: height,
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: widget.controller,
                  builder: (context, _) {
                    final controller = widget.controller;
                    if (!controller.visible || totalRows == 0) {
                      _resetSchedule();
                      return const SizedBox.shrink();
                    }
                    _syncActiveFlights(
                      controller: controller,
                      width: width,
                      rows: rows,
                      totalRows: totalRows,
                      fontSize: fontSize,
                      style: style,
                      scaler: scaler,
                    );
                    final screenMs = controller.effectiveScreenMs;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (final active in _active.values)
                          Positioned(
                            key: ValueKey(
                              'danmaku-item-${active.flight.item.id}',
                            ),
                            left: 0,
                            top: 8 + active.flight.lane * rowHeight,
                            width: active.flight.width,
                            height: rowHeight,
                            child: _DanmakuMotion(
                              flight: active.flight,
                              width: width,
                              screenMs: screenMs,
                              spawnScreenMs: active.spawnScreenMs,
                              moving: controller.moving,
                              revision: controller.motionRevision,
                              style: danmakuTextStyle(
                                widget.style,
                                fontSize,
                                itemColor: active.flight.item.color,
                              ),
                              scaler: scaler,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _DanmakuMotion extends StatefulWidget {
  const _DanmakuMotion({
    required this.flight,
    required this.width,
    required this.screenMs,
    required this.spawnScreenMs,
    required this.moving,
    required this.revision,
    required this.style,
    required this.scaler,
  });
  final DanmakuFlight flight;
  final double width;
  final int screenMs;
  final int spawnScreenMs;
  final bool moving;
  final int revision;
  final TextStyle style;
  final TextScaler scaler;

  @override
  State<_DanmakuMotion> createState() => _DanmakuMotionState();
}

class _DanmakuMotionState extends State<_DanmakuMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_DanmakuMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    final elapsedNow = (widget.screenMs - widget.spawnScreenMs).clamp(
      0,
      widget.flight.durationMs,
    );
    final elapsedAnimated = (_motion.value * widget.flight.durationMs).round();
    final needResync =
        oldWidget.revision != widget.revision ||
        oldWidget.moving != widget.moving ||
        oldWidget.width != widget.width ||
        oldWidget.spawnScreenMs != widget.spawnScreenMs ||
        oldWidget.flight.width != widget.flight.width ||
        oldWidget.flight.item.timeMs != widget.flight.item.timeMs ||
        oldWidget.flight.durationMs != widget.flight.durationMs ||
        (!_motion.isAnimating && widget.moving) ||
        (elapsedNow - elapsedAnimated).abs() > 450;
    if (needResync) {
      _sync();
    }
    if (oldWidget.style != widget.style || oldWidget.scaler != widget.scaler) {
      setState(() {});
    }
  }

  void _sync() {
    _motion.stop();
    final lifetime = widget.flight.durationMs;
    final elapsed = (widget.screenMs - widget.spawnScreenMs).clamp(0, lifetime);
    _motion.value = elapsed / lifetime;
    if (widget.moving && elapsed < lifetime) {
      final step = (lifetime - elapsed).clamp(1, 750);
      _motion.animateTo(
        (elapsed + step) / lifetime,
        duration: Duration(milliseconds: step),
        curve: Curves.linear,
      );
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _motion,
    child: RepaintBoundary(
      child: Text(
        widget.flight.text,
        style: widget.style,
        textScaler: widget.scaler,
        textDirection: TextDirection.ltr,
        maxLines: 1,
        softWrap: false,
      ),
    ),
    builder: (context, child) => Transform.translate(
      key: ValueKey('danmaku-motion-${widget.flight.item.id}'),
      offset: Offset(
        widget.flight.item.mode == DanmakuMode.scroll
            ? widget.width -
                  (widget.width + widget.flight.width) * _motion.value
            : (widget.width - widget.flight.width) / 2,
        0,
      ),
      child: child,
    ),
  );
}
