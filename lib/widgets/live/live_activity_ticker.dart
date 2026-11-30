import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

/// One passing line above the comments: «فلان حجز …» or «فلان انضم».
/// A reservation is what makes the undecided buy, so it is gold and stays
/// longer; a join is a quiet grey line.
class LiveActivity {
  final String text;
  final bool isPurchase;

  const LiveActivity.purchase(this.text) : isPurchase = true;
  const LiveActivity.joined(this.text) : isPurchase = false;
}

/// Shows [LiveActivity] lines one at a time, sliding in from the side. A
/// queue, so a burst of events is told in turn rather than flickering past;
/// joins are dropped when the queue is long — a sale is never dropped.
class LiveActivityTicker extends StatefulWidget {
  const LiveActivityTicker({super.key});

  @override
  State<LiveActivityTicker> createState() => LiveActivityTickerState();
}

class LiveActivityTickerState extends State<LiveActivityTicker> {
  static const _maxQueued = 6;

  final _queue = Queue<LiveActivity>();
  LiveActivity? _current;
  Timer? _timer;

  void add(LiveActivity activity) {
    if (!activity.isPurchase && _queue.length >= 2) return;
    if (_queue.length >= _maxQueued) {
      // Make room for the sale by dropping a waiting join, if there is one.
      final join = _queue.where((a) => !a.isPurchase).firstOrNull;
      if (join == null) return;
      _queue.remove(join);
    }
    _queue.add(activity);
    if (_current == null) _next();
  }

  void _next() {
    if (!mounted) return;
    if (_queue.isEmpty) {
      setState(() => _current = null);
      return;
    }
    final a = _queue.removeFirst();
    setState(() => _current = a);
    _timer?.cancel();
    _timer = Timer(
      a.isPurchase ? const Duration(milliseconds: 3200) : const Duration(milliseconds: 1800),
      _next,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _current;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      transitionBuilder: (child, animation) => SlideTransition(
        position: Tween<Offset>(begin: const Offset(0.4, 0), end: Offset.zero)
            .animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: a == null
          ? const SizedBox(height: 30, key: ValueKey('empty'))
          : Align(
              key: ValueKey(a),
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                height: 30,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  gradient: a.isPurchase
                      ? const LinearGradient(colors: [AppColors.gold, Color(0xFFFF8A3D)])
                      : null,
                  color: a.isPurchase ? null : Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(a.isPurchase ? Icons.shopping_bag : Icons.waving_hand_outlined,
                        size: 15, color: a.isPurchase ? Colors.black : Colors.white70),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(context).width * 0.65),
                      child: Text(
                        a.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: a.isPurchase ? FontWeight.bold : FontWeight.normal,
                          color: a.isPurchase ? Colors.black : Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
