import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/chat.dart';
import 'package:marketplace_app/widgets/chat/chat_extras.dart';

Map<String, dynamic> _rest({Map<String, dynamic>? extra}) => {
      'id': 10,
      'sender': {'id': 1},
      'sender_name': 'buyer',
      'content': 'نعم',
      'message_type': 'user',
      'is_read': false,
      'created_at': '2026-11-30T10:00:00Z',
      ...?extra,
    };

void main() {
  group('ChatMessage', () {
    test('reply, edit and delete-for-everyone are read', () {
      final m = ChatMessage.fromJson(_rest(extra: {
        'reply_to': {
          'id': 9,
          'sender_id': 2,
          'sender_name': 'seller',
          'content': 'هل متوفر؟',
          'type': 'user',
        },
        'edited_at': '2026-11-30T10:05:00Z',
        'can_edit': true,
        'can_delete_for_everyone': true,
      }));
      expect(m.replyTo!.id, 9);
      expect(m.replyTo!.preview, 'هل متوفر؟');
      expect(m.editedAt, isNotNull);
      expect(m.canEdit, isTrue);
      expect(m.canDeleteForEveryone, isTrue);

      final gone = ChatMessage.fromJson(_rest(extra: {'is_deleted_for_everyone': true}));
      expect(gone.isDeletedForEveryone, isTrue);
    });

    test('a quoted picture or deleted message reads sensibly', () {
      expect(
        ChatReplyRef.fromJson({'id': 1, 'content': '', 'has_image': true})!.preview,
        '📷 صورة',
      );
      expect(
        ChatReplyRef.fromJson({'id': 1, 'content': 'x', 'is_deleted': true})!.preview,
        'حُذفت هذه الرسالة',
      );
      expect(ChatReplyRef.fromJson(null), isNull);
    });

    test('my own socket message is mine to edit; another is not', () {
      final event = {
        'message_id': 5,
        'sender_id': 1,
        'sender': 'me',
        'message': 'hi',
        'message_type': 'user',
        'timestamp': '2026-11-30T10:00:00Z',
        'client_id': 'c-1',
      };
      final mine = ChatMessage.fromWsEvent(event, myId: 1);
      expect(mine.canEdit, isTrue);
      expect(mine.canDeleteForEveryone, isTrue);
      expect(mine.clientId, 'c-1');
      final theirs = ChatMessage.fromWsEvent(event, myId: 2);
      expect(theirs.canEdit, isFalse);
    });

    test('an offer past its clock is expired', () {
      final past = DateTime.now().toUtc().subtract(const Duration(hours: 1));
      final m = ChatMessage.fromJson(_rest(extra: {
        'message_type': 'offer',
        'offer_amount': '20000.00',
        'offer_status': 'pending',
        'offer_expires_at': past.toIso8601String(),
      }));
      expect(m.offerExpired, isTrue);
      expect(offerClockText(m), 'انتهت مدة العرض');
    });

    test('a counter-offer is an offer', () {
      final m = ChatMessage.fromJson(_rest(extra: {'message_type': 'counter_offer'}));
      expect(m.isOffer, isTrue);
      expect(m.isCounterOffer, isTrue);
    });

    test('a failed bubble can go back to pending', () {
      final p = ChatMessage.pending(id: -1, senderId: 1, content: 'x', clientId: 'c');
      final failed = p.copyWith(isPending: false, isFailed: true);
      expect(failed.isFailed, isTrue);
      expect(failed.clientId, 'c');
      final again = failed.copyWith(isPending: true, isFailed: false);
      expect(again.isPending, isTrue);
      expect(again.isFailed, isFalse);
    });

    test('delete for everyone clears the picture', () {
      final m = ChatMessage.fromJson(_rest(extra: {'attachment_url': 'https://x/a.jpg'}));
      final gone = m.copyWith(content: '', isDeletedForEveryone: true, clearAttachment: true);
      expect(gone.attachmentUrl, isNull);
    });
  });

  test('the conversation reads last seen', () {
    final c = ChatConversation.fromJson({
      'id': 1,
      'messages': [],
      'other_user_last_seen': '2026-11-30T09:00:00Z',
    });
    expect(c.otherUserLastSeen, isNotNull);
  });

  testWidgets('quick replies differ for the seller and the buyer', (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async =>
                picked = await showQuickRepliesSheet(context, asSeller: true),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('السعر نهائي'), findsOneWidget);
    expect(find.text('هل المنتج متوفر؟'), findsNothing);
    await tester.tap(find.text('السعر نهائي'));
    await tester.pumpAndSettle();
    expect(picked, 'السعر نهائي');
  });

  testWidgets('a quote shows who and what', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatQuote(
          reply: const ChatReplyRef(
              id: 1, senderId: 2, senderName: 'seller', content: 'متوفر', type: 'user'),
          nameOf: (r) => r.senderName,
        ),
      ),
    ));
    expect(find.text('seller'), findsOneWidget);
    expect(find.text('متوفر'), findsOneWidget);
  });
}
