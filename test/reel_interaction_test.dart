import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/reel.dart';
import 'package:marketplace_app/widgets/reels/reel_overlay.dart';

Map<String, dynamic> _reelJson({Map<String, dynamic>? extra}) => {
      'id': 1,
      'store': {'id': 2, 'name': 'متجر', 'owner_username': 'o'},
      'caption': 'قميص صيفي',
      'video_url': 'https://x/v.mp4',
      'duration_seconds': 10,
      'view_count': 4,
      'likes_count': 0,
      'comments_count': 3,
      'is_liked_by_me': false,
      'status': 'published',
      'created_at': '2026-11-30T10:00:00Z',
      ...?extra,
    };

Widget _host(Reel reel, {VoidCallback? onFollow}) => MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: ReelOverlay(
            reel: reel,
            onLikeToggle: () {},
            onCommentTap: () {},
            onShareTap: () {},
            onStoreTap: () {},
            onMuteToggle: () {},
            isMuted: true,
            onFollowTap: onFollow,
            onTagTap: () {},
          ),
        ),
      ),
    );

void main() {
  test('comment likes and pin are read', () {
    final c = ReelComment.fromJson(
        {'id': 1, 'likes_count': 4, 'is_liked_by_me': true, 'is_pinned': true});
    expect(c.likesCount, 4);
    expect(c.isLikedByMe, isTrue);
    expect(c.isPinned, isTrue);
    final bare = ReelComment.fromJson({'id': 2});
    expect(bare.likesCount, 0);
    expect(bare.isPinned, isFalse);
  });

  test('copyWith keeps likes on a comment', () {
    final c = ReelComment.fromJson({'id': 1, 'likes_count': 2, 'is_pinned': true});
    final liked = c.copyWith(isLikedByMe: true, likesCount: 3);
    expect(liked.likesCount, 3);
    expect(liked.isPinned, isTrue);
  });

  test('follow state and top comment are read and kept', () {
    final reel = Reel.fromJson(_reelJson(extra: {
      'is_following_store': true,
      'top_comment': {'username': 'سارة', 'content': 'كم السعر؟', 'is_store_owner': false},
    }));
    expect(reel.isFollowingStore, isTrue);
    expect(reel.topComment!.content, 'كم السعر؟');
    final liked = reel.copyWith(likesCount: 1);
    expect(liked.isFollowingStore, isTrue);
    expect(liked.topComment, isNotNull);
    expect(Reel.fromJson(_reelJson()).topComment, isNull);
  });

  testWidgets('the top comment shows under the caption', (tester) async {
    await tester.pumpWidget(_host(Reel.fromJson(_reelJson(extra: {
      'top_comment': {'username': 'سارة', 'content': 'كم السعر؟'},
    }))));
    expect(find.textContaining('كم السعر؟', findRichText: true), findsOneWidget);
  });

  testWidgets('the follow badge shows only for a store not followed', (tester) async {
    await tester.pumpWidget(_host(Reel.fromJson(_reelJson()), onFollow: () {}));
    expect(find.byIcon(Icons.add), findsOneWidget);

    await tester.pumpWidget(_host(
        Reel.fromJson(_reelJson(extra: {'is_following_store': true})),
        onFollow: () {}));
    expect(find.byIcon(Icons.add), findsNothing);

    // The owner's own reel passes no callback: no badge either.
    await tester.pumpWidget(_host(Reel.fromJson(_reelJson())));
    expect(find.byIcon(Icons.add), findsNothing);
  });

  testWidgets('the product line becomes a card after three seconds', (tester) async {
    await tester.pumpWidget(_host(Reel.fromJson(_reelJson(extra: {
      'item': {'id': 9, 'name': 'قميص', 'price': '25000'},
    }))));
    expect(find.text('اشترِ'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('اشترِ'), findsOneWidget);
  });

  testWidgets('a sold-out product card does not say buy', (tester) async {
    await tester.pumpWidget(_host(Reel.fromJson(_reelJson(extra: {
      'item': {'id': 9, 'name': 'قميص', 'price': '25000', 'sold_out': true},
    }))));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('اشترِ'), findsNothing);
    expect(find.text('نفدت الكمية'), findsOneWidget);
  });
}
