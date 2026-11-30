import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/reel.dart';

Map<String, dynamic> _reel({Map<String, dynamic>? item, Object? completionRate}) => {
      'id': 1,
      'store': {'id': 2, 'name': 's', 'owner_username': 'o'},
      'caption': '',
      'video_url': 'https://x/v.mp4',
      'item': item,
      'duration_seconds': 10,
      'view_count': 4,
      'likes_count': 0,
      'comments_count': 0,
      'is_liked_by_me': false,
      'status': 'published',
      'created_at': '2026-11-28T10:00:00Z',
      'completion_rate': completionRate,
    };

void main() {
  test('sold-out tagged item is read', () {
    final reel = Reel.fromJson(_reel(item: {'id': 9, 'name': 'قميص', 'sold_out': true}));
    expect(reel.item!.soldOut, isTrue);
  });

  test('an older server without sold_out means in stock', () {
    final reel = Reel.fromJson(_reel(item: {'id': 9, 'name': 'قميص'}));
    expect(reel.item!.soldOut, isFalse);
  });

  test('completion rate is read, null when not sent', () {
    expect(Reel.fromJson(_reel(completionRate: 75)).completionRate, 75);
    expect(Reel.fromJson(_reel()).completionRate, isNull);
  });

  test('copyWith keeps the completion rate', () {
    final reel = Reel.fromJson(_reel(completionRate: 40));
    expect(reel.copyWith(likesCount: 3).completionRate, 40);
  });
}
