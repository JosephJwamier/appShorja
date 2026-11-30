import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/live_comment.dart';
import 'package:marketplace_app/widgets/live/live_comments_panel.dart';

LiveComment _c(int id, String text, {bool host = false}) => LiveComment(
      id: id,
      userId: id,
      username: 'u$id',
      content: text,
      createdAt: DateTime(2026, 11, 30),
      isHost: host,
    );

Widget _host(List<LiveComment> comments, {LiveComment? pinned, List<String> quick = const [], ValueChanged<String>? onSend}) {
  return MaterialApp(
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Align(
          alignment: Alignment.bottomCenter,
          child: LiveCommentsPanel(
            comments: comments,
            currentUserId: 99,
            onSend: onSend ?? (_) {},
            pinned: pinned,
            quickReplies: quick,
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('is_host is read, absent means a viewer', () {
    expect(LiveComment.fromJson({'id': 1, 'is_host': true}).isHost, isTrue);
    expect(LiveComment.fromJson({'id': 1}).isHost, isFalse);
  });

  testWidgets('a lone comment sits at the bottom, not the top', (tester) async {
    await tester.pumpWidget(_host([_c(1, 'أول تعليق')]));
    final list = tester.getRect(find.byType(AnimatedList));
    final bubble = tester.getRect(find.text('أول تعليق'));
    expect(list.bottom - bubble.bottom, lessThan(60));
    expect(bubble.top - list.top, greaterThan(60));
  });

  testWidgets('the newest comment is the lowest', (tester) async {
    await tester.pumpWidget(_host([_c(1, 'قديم'), _c(2, 'جديد')]));
    expect(tester.getRect(find.text('جديد')).top,
        greaterThan(tester.getRect(find.text('قديم')).top));
  });

  testWidgets('a comment arriving later lands at the bottom', (tester) async {
    final comments = [_c(1, 'قديم')];
    await tester.pumpWidget(_host(comments));
    await tester.pumpWidget(_host([...comments, _c(2, 'وصل الآن')]));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('وصل الآن')).top,
        greaterThan(tester.getRect(find.text('قديم')).top));
  });

  testWidgets("the seller's comment carries the badge", (tester) async {
    await tester.pumpWidget(_host([_c(1, 'أهلاً بكم', host: true), _c(2, 'مرحبا')]));
    expect(find.text('التاجر'), findsOneWidget);
  });

  testWidgets('the pinned comment shows above the list', (tester) async {
    await tester.pumpWidget(_host([_c(1, 'x')], pinned: _c(5, 'خصم لأول خمسة')));
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    expect(find.textContaining('خصم لأول خمسة', findRichText: true), findsOneWidget);
  });

  testWidgets('a quick reply sends at once', (tester) async {
    String? sent;
    await tester.pumpWidget(_host([], quick: ['كم السعر؟'], onSend: (t) => sent = t));
    await tester.tap(find.text('كم السعر؟'));
    expect(sent, 'كم السعر؟');
  });
}
