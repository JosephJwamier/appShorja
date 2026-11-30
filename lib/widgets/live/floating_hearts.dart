import 'dart:math';

import 'package:flutter/material.dart';

/// Hearts that rise from the bottom corner, sway and fade — TikTok's taps.
/// The parent calls [FloatingHeartsState.burst] through a GlobalKey: for the
/// viewer's own taps and for everyone else's (the `hearts` live event).
///
/// Capped at [_maxOnScreen] so a crowd tapping away cannot pile up hundreds
/// of animations on a cheap phone; past the cap a burst is simply dropped,
/// which nobody can tell apart from a full screen of hearts.
class FloatingHearts extends StatefulWidget {
  const FloatingHearts({super.key});

  @override
  State<FloatingHearts> createState() => FloatingHeartsState();
}

class FloatingHeartsState extends State<FloatingHearts> {
  static const _maxOnScreen = 24;
  static const _colors = [
    Color(0xFFFF3B6B), Color(0xFFFF6FA5), Color(0xFFFFB347),
    Color(0xFFFF4D4D), Color(0xFFE35BFF), Color(0xFFFFD166),
  ];

  final _random = Random();
  final _hearts = <_Heart>[];
  int _nextId = 0;

  /// [count] hearts, a little apart so a batch reads as a stream.
  /// [mine] hearts are bigger: the viewer sees their own tap answered.
  void burst({int count = 1, bool mine = false}) {
    final n = count.clamp(1, 8);
    for (var i = 0; i < n; i++) {
      Future.delayed(Duration(milliseconds: i * 120), () {
        if (!mounted || _hearts.length >= _maxOnScreen) return;
        setState(() => _hearts.add(_Heart(
              id: _nextId++,
              color: _colors[_random.nextInt(_colors.length)],
              size: mine ? 34 : 24 + _random.nextDouble() * 8,
              drift: (_random.nextDouble() - 0.5) * 70,
              duration: Duration(milliseconds: 1800 + _random.nextInt(900)),
            )));
      });
    }
  }

  void _remove(int id) {
    if (!mounted) return;
    setState(() => _hearts.removeWhere((h) => h.id == id));
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final h in _hearts)
            _FlyingHeart(key: ValueKey(h.id), heart: h, onDone: () => _remove(h.id)),
        ],
      ),
    );
  }
}

class _Heart {
  final int id;
  final Color color;
  final double size;
  final double drift;
  final Duration duration;

  _Heart({
    required this.id,
    required this.color,
    required this.size,
    required this.drift,
    required this.duration,
  });
}

class _FlyingHeart extends StatefulWidget {
  final _Heart heart;
  final VoidCallback onDone;

  const _FlyingHeart({super.key, required this.heart, required this.onDone});

  @override
  State<_FlyingHeart> createState() => _FlyingHeartState();
}

class _FlyingHeartState extends State<_FlyingHeart> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: widget.heart.duration)
        ..forward().whenComplete(widget.onDone);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        final rise = 260 * Curves.easeOut.transform(t);
        final sway = sin(t * pi * 2) * 12 + widget.heart.drift * t;
        final scale = t < 0.15 ? Curves.easeOutBack.transform(t / 0.15) : 1.0;
        final opacity = t > 0.6 ? (1 - (t - 0.6) / 0.4) : 1.0;
        return Positioned(
          right: 18 + sway,
          bottom: rise,
          child: Opacity(
            opacity: opacity.clamp(0.0, 1.0),
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
      child: Icon(Icons.favorite, color: widget.heart.color, size: widget.heart.size),
    );
  }
}
