import 'package:flutter/foundation.dart';

import '../models/auction.dart';
import '../models/listing.dart';
import '../models/live_session.dart';
import '../services/auction_service.dart';
import '../services/item_service.dart';
import '../services/live_session_service.dart';

/// Everything the home page shows, section by section, and the endless
/// «اكتشف المزيد» grid under them.
///
/// The grid is «مقترح لك» carried on (its first ten are the strip above),
/// then the newest of everything once the ranked pool runs out. Nothing in it
/// repeats what a section above already showed.
///
/// A refresh fetches first and swaps after, so the page never empties and
/// jumps while it waits.
class HomeFeedProvider extends ChangeNotifier {
  final _items = ItemService();
  final _auctions = AuctionService();
  final _live = LiveSessionService();

  static const stripSize = 10;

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

  int _recPage = 1;
  bool _recDone = false;
  int _generalPage = 0;
  final Set<int> _seen = {};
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

    final recFuture = _items.fetchHomeRecommendations(pageSize: 20);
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
    var recFailed = false;
    try {
      rec = await recFuture;
    } catch (e) {
      rec = HomeRecommendations.empty;
      recFailed = true;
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
    final above = <int>{};
    List<FixedListing> fresh(List<FixedListing> list, {int? max}) {
      final out = <FixedListing>[];
      for (final l in list) {
        if (above.add(l.id)) out.add(l);
        if (max != null && out.length >= max) break;
      }
      return out;
    }

    recentlyViewed = fresh(recentlyViewed);
    recommended = fresh(rec.listings, max: stripSize);
    deals = fresh(deals);
    nearMe = fresh(results[4] as List<FixedListing>);

    _seen
      ..clear()
      ..addAll(above);
    _recPage = 1;
    _recDone = !rec.hasMore;
    _generalPage = 0;
    discover = rec.listings.where((l) => _seen.add(l.id)).toList();
    hasMore = true;
    moreError = null;
    // The page is only «failed» when nothing at all came back.
    error = recFailed && discover.isEmpty && deals.isEmpty && live.isEmpty
        ? 'تعذّر تحميل المنتجات — تحقّق من الاتصال'
        : null;
    loadingFirst = false;
    _loaded = true;
    notifyListeners();

    // A short first page (most of it went to the strips): fill the grid.
    if (discover.length < 8) await loadMore(token: token);
  }

  Future<void> loadMore({required String token}) async {
    if (loadingMore || !hasMore || loadingFirst) return;
    final gen = _generation;
    loadingMore = true;
    moreError = null;
    notifyListeners();
    try {
      // Pages whose every listing was already shown add nothing: keep going a
      // few pages rather than stop with an empty spinner.
      var added = 0;
      for (var tries = 0; tries < 4 && added == 0 && hasMore; tries++) {
        final List<FixedListing> page;
        if (!_recDone) {
          _recPage++;
          final rec = await _items.fetchHomeRecommendations(
              page: _recPage, pageSize: 20);
          page = rec.listings;
          if (!rec.hasMore) _recDone = true;
        } else {
          _generalPage++;
          final result = await _items.fetchFixedListingsPaginated(
            accessToken: token,
            page: _generalPage,
            extra: const {'exclude_mine': 'true'},
          );
          page = result.listings;
          if (!result.hasMore) hasMore = false;
        }
        if (gen != _generation) return;
        // The general list also carries reserved items: nobody can buy those.
        final fresh = page
            .where((l) => l.item.status == 'active' && _seen.add(l.id))
            .toList();
        discover = [...discover, ...fresh];
        added += fresh.length;
      }
    } catch (e) {
      if (gen == _generation) {
        moreError = e.toString().replaceFirst('Exception: ', '');
      }
    } finally {
      if (gen == _generation) {
        loadingMore = false;
        notifyListeners();
      }
    }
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
