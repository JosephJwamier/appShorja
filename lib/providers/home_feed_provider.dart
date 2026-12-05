import 'package:flutter/foundation.dart';

import '../models/auction.dart';
import '../models/listing.dart';
import '../models/live_session.dart';
import '../services/auction_service.dart';
import '../services/item_service.dart';
import '../services/live_session_service.dart';
import '../utils/error_text.dart';

/// Everything the home page shows, section by section, and the endless
/// «اكتشف المزيد» grid under them.
///
/// The grid is the whole shop, in the order the server picks for this person
/// (`/listings/fixed/discover/`): their interests, then their governorate,
/// then everything else. What a section above already shows is not dropped —
/// it waits and closes the grid, so every product is in it once and a small
/// catalogue never leaves it empty.
///
/// A refresh fetches first and swaps after, so the page never empties and
/// jumps while it waits.
class HomeFeedProvider extends ChangeNotifier {
  final _items = ItemService();
  final _auctions = AuctionService();
  final _live = LiveSessionService();

  static const stripSize = 10;
  static const _pageSize = 20;

  List<FixedListing> recommended = [];
  List<FixedListing> recentlyViewed = [];
  List<FixedListing> deals = [];
  List<FixedListing> nearMe = [];
  List<LiveSession> live = [];
  List<Auction> endingSoon = [];

  /// The server knows what this person likes (onboarding, views, buys...).
  bool personalized = false;

  /// Their categories, strongest first — the categories row follows it.
  List<int> topCategoryIds = [];

  List<FixedListing> discover = [];
  bool loadingFirst = false;
  bool loadingMore = false;
  bool hasMore = true;
  String? error;
  String? moreError;

  bool _loaded = false;
  bool get loaded => _loaded;

  int _discoverPage = 0;
  final Set<int> _inGrid = {};
  final Set<int> _above = {};
  List<FixedListing> _later = [];
  int _generation = 0;

  void clear() {
    _generation++;
    recommended = [];
    recentlyViewed = [];
    deals = [];
    nearMe = [];
    live = [];
    endingSoon = [];
    personalized = false;
    topCategoryIds = [];
    discover = [];
    _later = [];
    error = null;
    moreError = null;
    hasMore = true;
    _loaded = false;
    notifyListeners();
  }

  Future<void> load({required String token, required bool signedIn}) async {
    final gen = ++_generation;
    if (!_loaded) {
      loadingFirst = true;
      error = null;
      notifyListeners();
    }

    final recFuture = _items.fetchHomeRecommendations(pageSize: _pageSize);
    final discoverFuture = _items.fetchDiscover(pageSize: _pageSize);
    final dealsFuture = _safe(() async => (await _items.fetchDeals()).listings);
    final liveFuture = _safe(() async => (await _live.fetchLiveSessions(
            accessToken: token, status: 'live'))
        .sessions
        .take(10)
        .toList());
    final auctionsFuture = _safe(() async => (await _auctions.fetchAuctions(
            accessToken: token,
            activeOnly: true,
            ordering: 'end_time',
            endsBefore: DateTime.now().add(const Duration(hours: 24))))
        .auctions
        .take(10)
        .toList());
    final recentFuture = signedIn
        ? _safe(_items.fetchRecentlyViewed)
        : Future.value(<FixedListing>[]);
    final nearFuture = signedIn
        ? _safe(() async => (await _items.fetchFixedListingsPaginated(
                accessToken: token,
                pageSize: 10,
                extra: const {'near_me': 'true', 'exclude_mine': 'true'}))
            .listings)
        : Future.value(<FixedListing>[]);

    HomeRecommendations rec;
    try {
      rec = await recFuture;
    } catch (e) {
      rec = HomeRecommendations.empty;
    }
    ({List<FixedListing> listings, bool hasMore})? first;
    String? discoverError;
    try {
      first = await discoverFuture;
    } catch (e) {
      discoverError = errorText(e);
    }
    final results = await Future.wait<Object>([
      dealsFuture, liveFuture, auctionsFuture, recentFuture, nearFuture,
    ]);
    if (gen != _generation) return;

    deals = results[0] as List<FixedListing>;
    live = results[1] as List<LiveSession>;
    endingSoon = results[2] as List<Auction>;
    recentlyViewed = results[3] as List<FixedListing>;
    personalized = rec.personalized;
    topCategoryIds = rec.topCategoryIds;

    // Above the grid, top to bottom, each shown once: what you opened, then
    // what is picked for you, then deals, then your governorate.
    _above.clear();
    List<FixedListing> fresh(List<FixedListing> list, {int? max}) {
      final out = <FixedListing>[];
      for (final l in list) {
        if (_above.add(l.id)) out.add(l);
        if (max != null && out.length >= max) break;
      }
      return out;
    }

    recentlyViewed = fresh(recentlyViewed);
    recommended = fresh(rec.listings, max: stripSize);
    deals = fresh(deals);
    nearMe = fresh(results[4] as List<FixedListing>);

    _inGrid.clear();
    _later = [];
    discover = [];
    _discoverPage = 1;
    hasMore = first?.hasMore ?? true;
    moreError = null;
    if (first != null) _take(first.listings);
    if (first != null && !first.hasMore) _close();

    // The page is only «failed» when nothing at all came back.
    error = discoverError != null &&
            discover.isEmpty &&
            recommended.isEmpty &&
            deals.isEmpty &&
            live.isEmpty
        ? discoverError
        : null;
    if (discoverError != null && error == null) {
      // The sections came; the grid's first page did not. Offer the retry
      // under the grid instead of blanking the page.
      moreError = discoverError;
      _discoverPage = 0;
    }
    loadingFirst = false;
    _loaded = true;
    notifyListeners();

    // A short first page (most of it is in the strips above): fill the grid.
    if (first != null && discover.length < 8 && hasMore) {
      await loadMore(token: token);
    }
  }

  Future<void> loadMore({required String token}) async {
    if (loadingMore || !hasMore || loadingFirst) return;
    final gen = _generation;
    loadingMore = true;
    moreError = null;
    notifyListeners();
    try {
      // A page that only holds what the strips show adds nothing now: keep
      // going a few pages rather than stop on an empty spinner.
      var added = 0;
      for (var tries = 0; tries < 4 && added == 0 && hasMore; tries++) {
        final page = await _items.fetchDiscover(
            page: _discoverPage + 1, pageSize: _pageSize);
        if (gen != _generation) return;
        _discoverPage++;
        added += _take(page.listings);
        if (!page.hasMore) added += _close();
      }
    } catch (e) {
      if (gen == _generation) moreError = errorText(e);
    } finally {
      if (gen == _generation) {
        loadingMore = false;
        notifyListeners();
      }
    }
  }

  /// Adds one page to the grid; returns how many went in now.
  int _take(List<FixedListing> page) {
    final split = splitDiscoverPage(page, inGrid: _inGrid, above: _above);
    discover = [...discover, ...split.now];
    _later = [..._later, ...split.later];
    return split.now.length;
  }

  /// The shop has no more pages: what the strips showed closes the grid.
  int _close() {
    final n = _later.length;
    discover = [...discover, ..._later];
    _later = [];
    hasMore = false;
    return n;
  }

  static Future<List<T>> _safe<T>(Future<List<T>> Function() run) async {
    try {
      return await run();
    } catch (_) {
      // A section that fails to load hides; it never blocks the page.
      return <T>[];
    }
  }
}

/// One page of «اكتشف المزيد», split in two: what goes in the grid now, and
/// what a section above already shows (kept for the end of the grid).
///
/// Each listing enters the grid once — `inGrid` remembers it, the waiting
/// ones included. A reserved one is skipped: nobody can buy it.
({List<FixedListing> now, List<FixedListing> later}) splitDiscoverPage(
  List<FixedListing> page, {
  required Set<int> inGrid,
  required Set<int> above,
}) {
  final now = <FixedListing>[];
  final later = <FixedListing>[];
  for (final l in page) {
    if (l.item.status != 'active' || !inGrid.add(l.id)) continue;
    (above.contains(l.id) ? later : now).add(l);
  }
  return (now: now, later: later);
}

/// The categories row, the person's strongest first, the rest as they were.
List<T> orderByInterest<T>(List<T> items, int Function(T) idOf, List<int> top) {
  if (top.isEmpty) return items;
  final rank = {for (var i = 0; i < top.length; i++) top[i]: i};
  final indexed = items.asMap().entries.toList()
    ..sort((a, b) {
      final ra = rank[idOf(a.value)] ?? top.length + a.key;
      final rb = rank[idOf(b.value)] ?? top.length + b.key;
      return ra.compareTo(rb);
    });
  return [for (final e in indexed) e.value];
}
