import 'package:cached_network_image/cached_network_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import '../../models/reel.dart';
import '../../theme/app_colors.dart';
import '../../utils/formatters.dart';
import '../../utils/bidi.dart';

/// The like/comment/tag/share + store-info chrome drawn over a reel's video,
/// styled after live_viewer_screen.dart's dark overlay (semi-transparent
/// black pills over full-bleed video) but laid out TikTok/Reels-style: a
/// vertical action column pinned to the screen's leading edge (RTL-aware via
/// PositionedDirectional) instead of live_viewer_screen's top-bar stat
/// chips, since a reels feed is one full-screen video per page rather than
/// a bounded video area with room for a top bar.
///
/// Purely presentational/controlled — all state (like toggling, comment
/// sheet, etc.) is owned by the parent screen, same convention as
/// LiveCommentsPanel.
class ReelOverlay extends StatelessWidget {
  final Reel reel;
  final VoidCallback onLikeToggle;
  final VoidCallback onCommentTap;
  final VoidCallback onShareTap;

  /// حفظ الريل في مفضلة المشاهد. اختياري: شاشة مشاهدة المحفوظات نفسها
  /// تمرّره، أمّا أي مُضيف لا يملك قائمة محفوظات فيُخفي الزرّ بتركه فارغاً
  /// بدل أن يعرض زرّاً لا يفعل شيئاً.
  final VoidCallback? onSaveToggle;
  final VoidCallback? onTagTap;
  final VoidCallback onStoreTap;
  final VoidCallback onMuteToggle;
  final bool isMuted;

  /// «➕» على صورة المتجر لمن لا يتابعه. null = لا زرّ (صاحب المتجر،
  /// أو شاشة لا متابعة فيها).
  final VoidCallback? onFollowTap;

  const ReelOverlay({
    super.key,
    required this.reel,
    required this.onLikeToggle,
    required this.onCommentTap,
    required this.onShareTap,
    this.onSaveToggle,
    this.onTagTap,
    required this.onStoreTap,
    required this.onMuteToggle,
    required this.isMuted,
    this.onFollowTap,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // شريط علوي: كتم/تشغيل الصوت فقط — بقية عناصر التحكم أسفل الشاشة.
        PositionedDirectional(
          top: 8,
          end: 8,
          child: _CircleIconButton(
            icon: isMuted ? Icons.volume_off : Icons.volume_up,
            onTap: onMuteToggle,
          ),
        ),
        // عمود الإجراءات (لايك / تعليق / وسم / مشاركة) — الحافة البادئة
        // (يمين الشاشة في RTL) على طراز TikTok/Reels.
        PositionedDirectional(
          bottom: 90,
          end: 10,
          child: Column(
            children: [
              _ActionButton(
                active: reel.isLikedByMe,
                icon: reel.isLikedByMe ? Icons.favorite : Icons.favorite_border,
                iconColor: reel.isLikedByMe ? AppColors.error : Colors.white,
                label: '${reel.likesCount}',
                onTap: onLikeToggle,
              ),
              const SizedBox(height: 18),
              _ActionButton(
                icon: Icons.mode_comment_outlined,
                label: '${reel.commentsCount}',
                onTap: onCommentTap,
              ),
              if (reel.hasTaggedItem) ...[
                const SizedBox(height: 18),
                _ActionButton(
                  icon: Icons.shopping_bag_outlined,
                  label: 'المنتج',
                  onTap: onTagTap ?? () {},
                ),
              ],
              if (onSaveToggle != null) ...[
                const SizedBox(height: 18),
                _ActionButton(
                  active: reel.isSavedByMe,
                  // ممتلئ/فارغ لا تغيّر لون: الحفظ خاصّ، ولون الإعجاب
                  // الأحمر هنا كان سيجعل الزرّين يُقرآن كشيء واحد.
                  icon: reel.isSavedByMe
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                  label: reel.isSavedByMe ? 'محفوظ' : 'حفظ',
                  onTap: onSaveToggle!,
                ),
              ],
              const SizedBox(height: 18),
              _ActionButton(
                icon: Icons.share_outlined,
                label: 'مشاركة',
                onTap: onShareTap,
              ),
            ],
          ),
        ),
        // معلومات المتجر + الوصف أسفل الشاشة، بعرض محدود كي لا يتداخل مع
        // عمود الإجراءات.
        PositionedDirectional(
          bottom: 16,
          start: 12,
          end: 74,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  onTap: onStoreTap,
                  child: Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: AppColors.primaryContainer,
                            backgroundImage: reel.store.logoUrl != null
                                ? CachedNetworkImageProvider(reel.store.logoUrl!)
                                : null,
                            child: reel.store.logoUrl == null
                                ? const Icon(Icons.storefront, size: 18, color: Colors.white)
                                : null,
                          ),
                          if (onFollowTap != null && !reel.isFollowingStore)
                            // متابعة بضغطة من الريل نفسه، بلا دخول صفحة المتجر.
                            PositionedDirectional(
                              bottom: -6,
                              start: 10,
                              child: GestureDetector(
                                onTap: onFollowTap,
                                child: Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFF3B6B),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 1.5),
                                  ),
                                  child: const Icon(Icons.add, size: 13, color: Colors.white),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          reel.store.name,
                          textDirection: titleDirectionOf(reel.store.name),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
                if (reel.caption.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    reel.caption,
                    textDirection: textDirectionOf(reel.caption),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ],
                if (reel.topComment != null) ...[
                  const SizedBox(height: 6),
                  // تعليق واحد يقول إنّ هنا حديثاً، ويفتح التعليقات بضغطة.
                  GestureDetector(
                    onTap: onCommentTap,
                    child: Row(
                      children: [
                        const Icon(Icons.chat_bubble_outline, size: 13, color: Colors.white70),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text.rich(
                            TextSpan(children: [
                              TextSpan(
                                text: '${isolate(reel.topComment!.username)}: ',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: reel.topComment!.isStoreOwner
                                      ? AppColors.gold
                                      : Colors.white,
                                ),
                              ),
                              TextSpan(text: isolate(reel.topComment!.content)),
                            ]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                                shadows: [Shadow(color: Colors.black54, blurRadius: 3)]),
                          ),
                        ),
                        if (reel.commentsCount > 1) ...[
                          const SizedBox(width: 6),
                          Text('${reel.commentsCount} تعليقاً',
                              style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
                        ],
                      ],
                    ),
                  ),
                ],
                if (reel.hasTaggedItem) ...[
                  const SizedBox(height: 8),
                  _ProductTag(key: ValueKey(reel.id), item: reel.item!, onTap: onTagTap),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ActionButton extends StatefulWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final VoidCallback onTap;

  /// إعجاب أو حفظ قائم: يقفز الزرّ لحظة يصير كذلك.
  final bool active;

  const _ActionButton({
    required this.icon,
    this.iconColor = Colors.white,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> with SingleTickerProviderStateMixin {
  late final AnimationController _bounce = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  @override
  void didUpdateWidget(covariant _ActionButton old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _bounce.forward(from: 0);
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        children: [
          AnimatedBuilder(
            animation: _bounce,
            builder: (context, child) {
              final t = _bounce.value;
              // يكبر ثم يرتدّ: 1 → 1.35 → 1
              final scale = t == 0 ? 1.0 : 1 + 0.35 * (t < 0.4 ? t / 0.4 : (1 - t) / 0.6);
              return Transform.scale(scale: scale, child: child);
            },
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                shape: BoxShape.circle,
              ),
              child: Icon(widget.icon, color: widget.iconColor, size: 26),
            ),
          ),
          const SizedBox(height: 4),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, a) => SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.5), end: Offset.zero).animate(a),
              child: FadeTransition(opacity: a, child: child),
            ),
            child: Text(
              widget.label,
              key: ValueKey(widget.label),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                shadows: [Shadow(color: Colors.black54, blurRadius: 3)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// المنتج الموسوم: سطر صغير أوّل ثلاث ثوانٍ (المشاهد يرى الفيديو أوّلاً)،
/// ثم بطاقة كاملة فيها الصورة والسعر وزرّ — هي ما يحوّل المشاهدة شراءً.
class _ProductTag extends StatefulWidget {
  final ReelItemRef item;
  final VoidCallback? onTap;

  const _ProductTag({super.key, required this.item, this.onTap});

  @override
  State<_ProductTag> createState() => _ProductTagState();
}

class _ProductTagState extends State<_ProductTag> {
  static const _delay = Duration(seconds: 3);
  bool _expanded = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_delay, () {
      if (mounted) setState(() => _expanded = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final priceText = item.soldOut
        ? 'نفدت الكمية'
        : item.price != null
            ? formatIqd(item.price!)
            : '';
    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        switchInCurve: Curves.easeOutBack,
        transitionBuilder: (child, a) => SizeTransition(
          sizeFactor: a,
          axisAlignment: 1,
          child: FadeTransition(opacity: a, child: child),
        ),
        child: !_expanded
            ? Container(
                key: const ValueKey('chip'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shopping_bag,
                        size: 14, color: item.soldOut ? Colors.white54 : AppColors.gold),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        priceText.isEmpty ? item.title : '${isolate(item.title)} — $priceText',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              )
            : Container(
                key: const ValueKey('card'),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [BoxShadow(blurRadius: 10, color: Colors.black38)],
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: item.imageUrl != null
                            ? CachedNetworkImage(imageUrl: item.imageUrl!, fit: BoxFit.cover)
                            : Container(
                                color: AppColors.primaryContainer,
                                child: const Icon(Icons.shopping_bag, color: Colors.white),
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(item.title,
                              textDirection: titleDirectionOf(item.title),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black87)),
                          if (priceText.isNotEmpty)
                            Text(priceText,
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: item.soldOut ? Colors.black45 : AppColors.primary)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: item.soldOut ? Colors.black26 : AppColors.primary,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(item.soldOut ? 'عرض' : 'اشترِ',
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12.5)),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CircleIconButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.4),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }
}
