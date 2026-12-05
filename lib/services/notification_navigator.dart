import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/reels_provider.dart';
import '../screens/active_representatives_screen.dart';
import '../screens/auction_details_screen.dart';
import '../screens/disputes_screen.dart';
import '../screens/live/live_viewer_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/received_requests_screen.dart';
import '../screens/reels/my_reels_screen.dart';
import '../screens/reels/reel_list_viewer_screen.dart';
import '../screens/resale_agreements_screen.dart';
import '../screens/reservations_screen.dart';
import '../screens/sent_requests_screen.dart';
import '../screens/store_chat_screen.dart';
import 'auction_service.dart';
import 'reel_service.dart';

int? _asInt(dynamic value) =>
    value == null ? null : int.tryParse(value.toString());

/// Routes a tapped push notification to its concrete destination screen
/// (chat thread, auction, or reservations) based on the FCM `data` payload,
/// instead of dropping the user on the generic notifications list.
///
/// [fallbackToList]: where nothing more specific fits, open the notifications
/// list. A tap from inside that list passes false — it is already there.
Future<void> navigateForNotificationTap(
  BuildContext context,
  String type,
  Map<String, dynamic> data, {
  bool fallbackToList = true,
}) async {
  final navigator = Navigator.of(context);

  switch (type) {
    case 'new_message':
      final chatId = _asInt(data['chat_id'] ?? data['conversation_id']);
      if (chatId != null) {
        navigator.push(
          MaterialPageRoute(builder: (_) => StoreChatScreen(chatId: chatId)),
        );
        return;
      }
      break;

    case 'new_bid':
    case 'outbid':
    case 'auction_ending_soon':
    case 'auction_started':
    case 'auto_bid_exhausted':
    case 'auction_lost':
    case 'auction_no_winner':
      final auctionId = _asInt(data['auction_id']);
      final accessToken =
          Provider.of<AuthProvider>(context, listen: false).accessToken;
      if (auctionId != null && accessToken != null) {
        try {
          final auction = await AuctionService().fetchAuctionDetails(
            accessToken: accessToken,
            auctionId: auctionId,
          );
          navigator.push(
            MaterialPageRoute(
              builder: (_) => AuctionDetailsScreen(auction: auction),
            ),
          );
        } catch (_) {
          navigator.push(
            MaterialPageRoute(builder: (_) => const NotificationsScreen()),
          );
        }
        return;
      }
      break;

    case 'live_stream_started':
      // وقت البث محدود: الإشعار يفتح البث نفسه لا قائمة الإشعارات.
      final sessionId = _asInt(data['live_session_id']);
      if (sessionId != null) {
        await openLiveViewer(context, sessionId);
        return;
      }
      break;

    case 'dispute_created':
    case 'dispute_resolved':
      // ردّ جديد أو نزاع جديد: النزاعات مرتّبة بالأحدث، فهو أعلاها.
      navigator.push(
        MaterialPageRoute(builder: (_) => const DisputesScreen()),
      );
      return;

    case 'general':
      // إشعار عام عن طلب بعينه (إلغاء بعد تسليم يداً بيد، فوز مزاد أُلغي…)
      // يذهب إلى الطلبات؛ وما سواه إلى القائمة.
      if (data['reservation_id'] != null) {
        navigator.push(
          MaterialPageRoute(builder: (_) => const ReservationsScreen()),
        );
        return;
      }
      if (data['transfer_id'] != null) {
        navigator.push(
          MaterialPageRoute(builder: (_) => const ResaleAgreementsScreen()),
        );
        return;
      }
      break;

    case 'auction_won':
    case 'reservation_created':
    case 'reservation_confirmed':
    case 'reservation_expiring':
    case 'reservation_completed':
    case 'installment_requested':
    case 'installment_approved':
    case 'installment_rejected':
    case 'payment_release_requested':
    case 'representative_sale':
    case 'representative_commission_paid':
    case 'handover_reminder':
    case 'payment_released':
    case 'reservation_expired':
    case 'reservation_handed_over':
    // طلب من الخارج: شُحن، وصل العراق، تذكير البائع، التأخّر والاسترداد.
    case 'abroad_shipped':
    case 'abroad_arrived':
    case 'abroad_ship_reminder':
    case 'abroad_not_shipped':
    case 'abroad_due':
    case 'abroad_late':
    case 'delivery_assigned':
    case 'delivery_arrived':
    case 'delivery_refused':
    case 'delivery_return_scheduled':
    case 'cash_collected':
    case 'reservation_cancelled_by_buyer':
    case 'reservation_cancelled_by_seller':
    case 'refund_processed':
      // 'auction_won' means a Reservation was created for the winner who
      // must now choose full payment vs. deposit+cash-at-delivery (same
      // choice as any other reservation) — so this lands on the
      // reservations list too, not the auction page. There's no
      // single-reservation detail screen reachable by id — ReservationDetail
      // takes a built Reservation plus its callbacks — so the list is the
      // best available destination for all of these. The pending one sits
      // at the top of it, which is where "أكمل الحجز" needs to land.
      navigator.push(
        MaterialPageRoute(builder: (_) => const ReservationsScreen()),
      );
      return;

    case 'representative_request':
      // Someone asked to represent one of the current user's items —
      // lands on the "incoming requests" inbox where they approve/reject.
      navigator.push(
        MaterialPageRoute(builder: (_) => const ReceivedRequestsScreen()),
      );
      return;

    case 'representative_rejected':
      // The current user's own request to represent an item was turned
      // down — this is where they sent it from.
      navigator.push(
        MaterialPageRoute(builder: (_) => const SentRequestsScreen()),
      );
      return;

    case 'representative_accepted':
    case 'representative_cancelled':
    case 'representative_permissions_updated':
      navigator.push(
        MaterialPageRoute(builder: (_) => const ActiveRepresentativesScreen()),
      );
      return;

    case 'resale_agreement_request':
    case 'resale_agreement_approved':
    case 'resale_agreement_rejected':
    case 'resale_agreement_cancelled':
      navigator.push(
        MaterialPageRoute(builder: (_) => const ResaleAgreementsScreen()),
      );
      return;

    case 'reel_liked':
      // إلى «ريلزاتي» لا إلى موجز الريلز: الإشعار يخصّ ريلاً يملكه
      // المستخدم، وهناك يرى أرقامه.
      navigator.push(
        MaterialPageRoute(builder: (_) => const MyReelsScreen()),
      );
      return;

    case 'reel_comment':
      // التعليق سؤال ينتظر جواباً، فلا يكفي أن نصل إلى شبكة الريلز:
      // يُفتح الريل نفسه، ثم ورقة التعليقات، مُمرَّرة إلى التعليق الذي
      // جاء منه الإشعار ومُظلِّلة له — وإلا بحث صاحبه عنه بين عشرات.
      navigator.push(
        MaterialPageRoute(
          builder: (_) => MyReelsScreen(
            openCommentsForReelId: _asInt(data['reel_id']),
            highlightCommentId: _asInt(data['comment_id']),
          ),
        ),
      );
      return;

    case 'reel_posted':
    case 'reel_comment_reply':
      // من رُدّ عليه غالباً مشترٍ لا صاحب الريل، فلا «ريلزاتي» هنا: يُفتح
      // الريل نفسه، ثم تعليقاته مُمرَّرةً إلى الردّ ومظلِّلةً له.
      final reelId = _asInt(data['reel_id']);
      final reelsProvider = Provider.of<ReelsProvider>(context, listen: false);
      final reel =
          reelId == null ? null : await ReelService().fetchReel(reelId: reelId);
      if (reel != null) {
        reelsProvider.showSingleReel(reel);
        navigator.push(
          MaterialPageRoute(
            builder: (_) => ReelListViewerScreen(
              source: ReelViewerSource.single,
              title: reel.store.name,
              initialIndex: 0,
              openCommentsHighlightId: _asInt(data['comment_id']),
            ),
          ),
        );
        return;
      }
      break;
  }

  if (!fallbackToList) return;
  navigator.push(
    MaterialPageRoute(builder: (_) => const NotificationsScreen()),
  );
}
