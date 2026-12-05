import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/auction.dart';
import '../../models/listing.dart';
import '../../models/live_session.dart';
import '../../screens/auction_details_screen.dart';
import '../../screens/live/live_viewer_screen.dart';
import '../../theme/app_colors.dart';
import '../../utils/formatters.dart';
import '../app_network_image.dart';
import '../gender_picker.dart';
import '../live/live_session_card.dart';
import 'home_product_card.dart';
import '../../utils/bidi.dart';

/// عنوان قسم مع «عرض الكل» اختياري.
class HomeSectionHeader extends StatelessWidget {
  final String title;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onViewAll;
  const HomeSectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.onViewAll,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: iconColor ?? AppColors.primary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.onSurface,
              ),
            ),
          ),
          if (onViewAll != null)
            GestureDetector(
              onTap: onViewAll,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('عرض الكل',
                        style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.bold,
                            fontSize: 12)),
                    Icon(Icons.chevron_right,
                        size: 16, color: AppColors.primary),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// صف أفقي من بطاقات المنتجات.
class ListingStrip extends StatelessWidget {
  final List<FixedListing> listings;
  const ListingStrip({super.key, required this.listings});

  static const cardWidth = 150.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: cardWidth + 150,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: listings.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => SizedBox(
          width: cardWidth,
          child: HomeProductCard(listing: listings[i]),
        ),
      ),
    );
  }
}

/// «مباشر الآن»: البث يفوت إن لم يُرَ، فيأتي قبل كل شيء آخر.
class LiveNowStrip extends StatelessWidget {
  final List<LiveSession> sessions;
  const LiveNowStrip({super.key, required this.sessions});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 220,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: sessions.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => SizedBox(
          width: 136,
          child: LiveSessionCard(
            session: sessions[i],
            onTap: () => openLiveViewer(context, sessions[i].id),
          ),
        ),
      ),
    );
  }
}

/// «مزادات تنتهي قريباً» مع عدّاد حيّ.
class EndingSoonStrip extends StatefulWidget {
  final List<Auction> auctions;
  const EndingSoonStrip({super.key, required this.auctions});

  @override
  State<EndingSoonStrip> createState() => _EndingSoonStripState();
}

class _EndingSoonStripState extends State<EndingSoonStrip> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.auctions.where((a) => a.isActive).toList();
    if (live.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 222,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: live.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => _AuctionTile(auction: live[i]),
      ),
    );
  }
}

String auctionCountdown(Duration left) {
  if (left.isNegative) return 'انتهى';
  final h = left.inHours;
  final m = left.inMinutes % 60;
  final s = left.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '${two(h)}:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

class _AuctionTile extends StatelessWidget {
  final Auction auction;
  const _AuctionTile({required this.auction});

  @override
  Widget build(BuildContext context) {
    final left = auction.endTime.difference(DateTime.now());
    final urgent = left.inMinutes < 60;
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => AuctionDetailsScreen(auction: auction)),
      ),
      child: Container(
        width: 150,
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.surfaceContainer),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(16)),
              child: AspectRatio(
                aspectRatio: 1.1,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    auction.item.firstImage != null
                        ? AppNetworkImage(auction.item.firstImage!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                Container(color: AppColors.surfaceContainer))
                        : Container(
                            color: AppColors.surfaceContainer,
                            child: const Icon(Icons.gavel,
                                color: AppColors.onSurfaceVariant)),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: urgent
                              ? AppColors.error
                              : Colors.black.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.timer_outlined,
                                size: 12, color: Colors.white),
                            const SizedBox(width: 3),
                            Text(auctionCountdown(left),
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(auction.item.title,
                      textDirection: titleDirectionOf(auction.item.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(formatIqd(auction.currentPrice),
                      style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryContainer)),
                  Text('${auction.bidCount} مزايدة',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// بانر «قريب منك» تحت الأقسام: يفتح الخريطة بمنتجات المنطقة ومتاجرها.
class NearMeBanner extends StatelessWidget {
  final VoidCallback onTap;
  const NearMeBanner({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [AppColors.primary, AppColors.primaryContainer],
            begin: Alignment.centerRight,
            end: Alignment.centerLeft,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.map_rounded,
                        color: Colors.white, size: 24),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'قريب منك',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'اكتشف المنتجات والمتاجر في منطقتك',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'استكشف',
                      style: TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// سؤال واحد لمن سجّل قبل أن يُسأل عند التسجيل: يختار فتختفي البطاقة
/// ويُعاد ترتيب الصفحة له.
class GenderPromptCard extends StatelessWidget {
  final ValueChanged<String> onPick;
  final bool saving;
  const GenderPromptCard({super.key, required this.onPick, this.saving = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                Icon(Icons.auto_awesome, color: AppColors.primary),
                SizedBox(width: 10),
                Expanded(
                  child: Text('نقترح لك ما يناسبك',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'أخبرنا إن كنت رجلاً أو امرأة — لا يراه أحد غيرك',
              style: TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            GenderPicker(value: '', onChanged: saving ? null : onPick),
          ],
        ),
      ),
    );
  }
}

/// بطاقة لمن لا يعرف الخادم اهتماماته بعد: ثلاث ضغطات تكفي.
class InterestsPromptCard extends StatelessWidget {
  final VoidCallback onTap;
  const InterestsPromptCard({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Material(
        color: AppColors.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(Icons.auto_awesome, color: AppColors.primary),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('اختر ما يهمّك',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 15)),
                      SizedBox(height: 2),
                      Text('نرتّب لك الصفحة بما تحبّ من الأقسام',
                          style: TextStyle(
                              fontSize: 12,
                              color: AppColors.onSurfaceVariant)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: AppColors.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// شريط للضيف: الاقتراحات تتعلّم منه بعد أن يدخل.
class GuestNudge extends StatelessWidget {
  final VoidCallback onTap;
  const GuestNudge({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Material(
        color: AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.person_add_alt_1_outlined,
                    color: AppColors.primary, size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text('سجّل لتصلك اقتراحات تناسبك',
                      style: TextStyle(fontSize: 13.5)),
                ),
                Text('سجّل',
                    style: TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
