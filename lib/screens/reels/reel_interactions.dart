import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/reel.dart';
import '../../providers/auth_provider.dart';
import '../../providers/reels_provider.dart';
import '../../providers/store_provider.dart';
import '../../services/reel_service.dart';
import '../../services/store_service.dart';
import '../../utils/auth_gate.dart';
import '../../widgets/report_bottom_sheet.dart';
import '../../utils/bidi.dart';

/// What the feed and a store's reel viewer share beyond their own like and
/// save buttons: the double-tap heart, following from the avatar, and the
/// long-press menu. Each screen supplies its like/save toggles.
mixin ReelInteractions<T extends StatefulWidget> on State<T> {
  /// The screen's own like toggle (optimistic, with its auth gate).
  Future<void> toggleLikeFor(Reel reel);

  /// The screen's own save toggle.
  Future<void> toggleSaveFor(Reel reel);

  final Set<int> _likingByDoubleTap = {};

  bool isOwnReel(Reel reel) =>
      context.read<StoreProvider>().myStore?.id == reel.store.id;

  /// Two taps like, they never unlike (TikTok's rule): reading the reel
  /// again from the provider, not the one the page was built with, so a
  /// second double-tap before the first answer does not undo it.
  Future<void> likeByDoubleTap(Reel reel) async {
    final fresh = context.read<ReelsProvider>().findReel(reel.id) ?? reel;
    if (fresh.isLikedByMe || _likingByDoubleTap.contains(reel.id)) return;
    _likingByDoubleTap.add(reel.id);
    try {
      await toggleLikeFor(fresh);
    } finally {
      _likingByDoubleTap.remove(reel.id);
    }
  }

  /// The ➕ on the store's avatar.
  Future<void> followStoreOf(Reel reel) async {
    if (!await requireAuth(context, reason: 'لمتابعة هذا المتجر')) return;
    if (!mounted) return;
    final token = context.read<AuthProvider>().accessToken;
    if (token == null) return;
    final provider = context.read<ReelsProvider>();
    final messenger = ScaffoldMessenger.of(context);
    provider.applyFollowUpdate(reel.store.id, true);
    final result = await StoreService().followStore(accessToken: token, storeId: reel.store.id);
    if (!mounted) return;
    if (!result.success) {
      provider.applyFollowUpdate(reel.store.id, false);
      messenger.showSnackBar(SnackBar(
          content: Text(result.message.isEmpty ? 'تعذّرت المتابعة' : result.message)));
    } else {
      messenger.showSnackBar(SnackBar(
        content: Text('تتابع الآن ${isolate(reel.store.name)}'),
        duration: const Duration(seconds: 2),
      ));
    }
  }

  /// Long press on the video: not interested, save, report.
  Future<void> openReelMenu(Reel reel) async {
    final own = isOwnReel(reel);
    final fresh = context.read<ReelsProvider>().findReel(reel.id) ?? reel;
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              if (!own)
                ListTile(
                  leading: const Icon(Icons.not_interested),
                  title: const Text('غير مهتم'),
                  subtitle: const Text('لن يظهر لك هذا الريل، وسنُقلّل ممّا يشبهه'),
                  onTap: () => Navigator.pop(sheetContext, 'hide'),
                ),
              ListTile(
                leading: Icon(fresh.isSavedByMe ? Icons.bookmark_remove : Icons.bookmark_add_outlined),
                title: Text(fresh.isSavedByMe ? 'إزالة من المحفوظات' : 'حفظ'),
                onTap: () => Navigator.pop(sheetContext, 'save'),
              ),
              if (!own)
                ListTile(
                  leading: const Icon(Icons.flag_outlined, color: Colors.red),
                  title: const Text('إبلاغ', style: TextStyle(color: Colors.red)),
                  onTap: () => Navigator.pop(sheetContext, 'report'),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'hide':
        if (!await requireAuth(context, reason: 'لتخصيص ما يظهر لك')) return;
        if (!mounted) return;
        context.read<ReelsProvider>().removeFromFeed(reel.id);
        ReelService().markNotInterested(reelId: reel.id);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لن نعرض لك هذا الريل'),
          duration: Duration(seconds: 2),
        ));
        break;
      case 'save':
        await toggleSaveFor(fresh);
        break;
      case 'report':
        await showReportSheet(
          context,
          targetType: 'reel',
          targetId: reel.id,
          targetLabel: reel.caption.isNotEmpty ? reel.caption : 'ريل من ${reel.store.name}',
        );
        break;
    }
  }
}
