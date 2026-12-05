import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/models/live_session.dart';
import 'package:marketplace_app/providers/live_sessions_provider.dart';
import 'package:marketplace_app/services/live_session_service.dart';

typedef _Page = ({List<LiveSession> sessions, bool hasMore});

LiveSession _session(int id) => LiveSession.fromJson({
      'id': id,
      'title': 'live $id',
      'status': 'live',
      'store': {'id': 1, 'name': 'store'},
    });

/// Each call waits until the test completes it, so the order replies
/// arrive in is up to the test.
class _FakeService extends LiveSessionService {
  final calls = <({String ordering, int page, Completer<_Page> reply})>[];

  @override
  Future<_Page> fetchLiveSessions({
    required String accessToken,
    String ordering = '-current_viewer_count',
    String? status,
    int page = 1,
  }) {
    final reply = Completer<_Page>();
    calls.add((ordering: ordering, page: page, reply: reply));
    return reply.future;
  }
}

void main() {
  test('a reply for an ordering the user already left is dropped', () async {
    final service = _FakeService();
    final p = LiveSessionsProvider(service: service);

    final first = p.loadSessions(accessToken: '', ordering: '-current_viewer_count');
    final second = p.loadSessions(accessToken: '', ordering: '-started_at');
    expect(service.calls.map((c) => c.ordering),
        ['-current_viewer_count', '-started_at']);

    // The newest-first reply lands first, then the stale most-watched one.
    service.calls[1].reply.complete((sessions: [_session(2)], hasMore: false));
    await second;
    service.calls[0].reply.complete((sessions: [_session(1)], hasMore: true));
    await first;

    expect(p.ordering, '-started_at');
    expect(p.sessions.map((s) => s.id), [2]);
    expect(p.hasMore, isFalse);
    expect(p.isLoading, isFalse);
  });

  test('loadMore asks for page 2 and appends without duplicates', () async {
    final service = _FakeService();
    final p = LiveSessionsProvider(service: service);

    final load = p.loadSessions(accessToken: '');
    service.calls[0].reply
        .complete((sessions: [_session(1), _session(2)], hasMore: true));
    await load;

    final more = p.loadMore(accessToken: '');
    // A second scroll event while page 2 is on its way sends nothing.
    await p.loadMore(accessToken: '');
    expect(service.calls.length, 2);
    expect(service.calls[1].page, 2);

    // Stream 2 slid onto page 2 while the user scrolled.
    service.calls[1].reply
        .complete((sessions: [_session(2), _session(3)], hasMore: false));
    await more;

    expect(p.sessions.map((s) => s.id), [1, 2, 3]);
    expect(p.hasMore, isFalse);
    await p.loadMore(accessToken: '');
    expect(service.calls.length, 2, reason: 'no page after the last one');
  });

  test('a page 2 that arrives after a new ordering is dropped', () async {
    final service = _FakeService();
    final p = LiveSessionsProvider(service: service);

    final load = p.loadSessions(accessToken: '');
    service.calls[0].reply.complete((sessions: [_session(1)], hasMore: true));
    await load;

    final more = p.loadMore(accessToken: '');
    final reload = p.loadSessions(accessToken: '', ordering: '-likes_count');
    service.calls[2].reply.complete((sessions: [_session(9)], hasMore: false));
    await reload;
    service.calls[1].reply.complete((sessions: [_session(5)], hasMore: true));
    await more;

    expect(p.sessions.map((s) => s.id), [9]);
    expect(p.isLoadingMore, isFalse);
  });
}
