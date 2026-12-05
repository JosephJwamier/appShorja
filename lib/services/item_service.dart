import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/filter_params.dart';
import '../models/listing.dart';
import '../models/product.dart';
import 'package:image_picker/image_picker.dart';
import '../config/api_config.dart';
import 'api_client.dart';

class ItemService {
  static const String baseUrl = ApiConfig.baseUrl;
  final _client = ApiClient.instance;

  Future<List<FixedListing>> fetchFixedListings({
    required String accessToken,
  }) async {
    final response = await _client.get('/listings/fixed/');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw Exception('فشل جلب العروض');
      final results = decoded['results'] as List<dynamic>;
      return results
          .cast<Map<String, dynamic>>()
          .map((e) => FixedListing.fromJson(e))
          .toList();
    } else if (response.statusCode == 401) {
      throw Exception('الجلسة منتهية، سجّل دخولاً من جديد');
    } else {
      throw Exception('فشل جلب العروض');
    }
  }

  /// قراءة عامة: المسار مفتوح للضيوف، فالرمز اختياري.
  Future<FixedListing?> fetchListingById({
    String? accessToken,
    required int listingId,
  }) async {
    final response = await _client.get('/listings/fixed/$listingId/');
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return FixedListing.fromJson(body);
    }
    return null;
  }

  Future<FixedListing?> fetchListingByItemId({
    required String accessToken,
    required int itemId,
  }) async {
    final response =
        await _client.get('/listings/fixed/?item=$itemId&page_size=100');
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final results = (body['results'] as List?) ?? [];
      // لا نعتمد على أن الخادم قد صفّى النتائج فعلاً حسب "item" (بعض
      // نقاط النهاية تتجاهل معاملات الاستعلام غير المعرَّفة وتُعيد
      // الصفحة الافتراضية كاملة) — لذا نطابق العنصر يدوياً بمعرّفه
      // لتفادي فتح تفاصيل منتج مغاير لما ضغط عليه المستخدم.
      for (final r in results) {
        final map = r as Map<String, dynamic>;
        final itemJson = map['item'] as Map<String, dynamic>?;
        if (itemJson != null && itemJson['id'] == itemId) {
          return FixedListing.fromJson(map);
        }
      }
    }
    return null;
  }

  /// Personalized feed ranked by the current user's category interests
  /// (from onboarding + purchases/follows), with popular items filling out
  /// the rest of the page. Same paginated shape as [fetchFixedListingsPaginated]
  /// so both the home-screen preview and the "عرض الكل" screen can share it.
  /// Returns an empty/no-more result on failure — this is a "nice to have"
  /// section, never something that should block the home feed.
  Future<({List<FixedListing> listings, bool hasMore})>
      fetchRecommendedListingsPaginated({
    required String accessToken,
    int page = 1,
    int pageSize = 20,
  }) async {
    final response = await _client.get(
      '/listings/fixed/recommended/?page=$page&page_size=$pageSize',
    );

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return (listings: <FixedListing>[], hasMore: false);
      final results = decoded['results'] as List<dynamic>;
      return (
        listings: results
            .cast<Map<String, dynamic>>()
            .map((e) => FixedListing.fromJson(e))
            .toList(),
        hasMore: decoded['next'] != null,
      );
    }
    return (listings: <FixedListing>[], hasMore: false);
  }

  /// «مقترح لك» مع ما يرتّب به التطبيق الصفحة: هل يعرف الخادم اهتمامات
  /// المستخدم، وأقسامه المفضّلة بالترتيب.
  Future<HomeRecommendations> fetchHomeRecommendations({
    int page = 1,
    int pageSize = 20,
  }) async {
    final response = await _client.get(
      '/listings/fixed/recommended/?page=$page&page_size=$pageSize',
    );
    if (response.statusCode != 200) return HomeRecommendations.empty;
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) return HomeRecommendations.empty;
    return HomeRecommendations(
      listings: (decoded['results'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(FixedListing.fromJson)
          .toList(),
      hasMore: decoded['next'] != null,
      personalized: decoded['personalized'] as bool? ?? false,
      topCategoryIds: (decoded['top_category_ids'] as List<dynamic>? ?? const [])
          .whereType<int>()
          .toList(),
    );
  }

  /// «اكتشف المزيد»: كل المنتجات المعروضة، مرتّبة لهذا المستخدم على الخادم
  /// — اهتماماته، ثم محافظته، ثم الباقي. صفحة بعد صفحة حتى آخر منتج.
  Future<({List<FixedListing> listings, bool hasMore})> fetchDiscover({
    int page = 1,
    int pageSize = 20,
  }) async {
    final response = await _client
        .get('/listings/fixed/discover/?page=$page&page_size=$pageSize');
    if (response.statusCode != 200) {
      throw Exception('تعذّر تحميل المنتجات');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('تعذّر تحميل المنتجات');
    }
    return (
      listings: (decoded['results'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(FixedListing.fromJson)
          .toList(),
      hasMore: decoded['next'] != null,
    );
  }

  /// يُخبر الخادم أن صفحة المنتج فُتحت: «شاهدتها مؤخراً» واهتمام بقسمه.
  /// لا ينتظره أحد ولا يُظهر خطأً: هو إشارة لا إجراء.
  Future<void> markViewed(int listingId) async {
    try {
      await _client.post('/listings/fixed/$listingId/viewed/');
    } catch (_) {}
  }

  Future<List<FixedListing>> fetchRecentlyViewed() async {
    final response = await _client.get('/listings/fixed/recently_viewed/');
    if (response.statusCode != 200) return const [];
    final decoded = jsonDecode(response.body);
    if (decoded is! List) return const [];
    return decoded.cast<Map<String, dynamic>>().map(FixedListing.fromJson).toList();
  }

  /// صفقات اليوم الحقيقية من كل الكتالوج: اختيارات المنصة ثم أكبر خصم.
  Future<({List<FixedListing> listings, bool hasMore})> fetchDeals({
    int page = 1,
    int pageSize = 10,
  }) async {
    final response = await _client
        .get('/listings/fixed/deals/?page=$page&page_size=$pageSize');
    if (response.statusCode != 200) {
      return (listings: <FixedListing>[], hasMore: false);
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return (
      listings: (decoded['results'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(FixedListing.fromJson)
          .toList(),
      hasMore: decoded['next'] != null,
    );
  }

  /// The current user's favorited listings, most recently favorited first.
  /// Same paginated shape as [fetchFixedListingsPaginated] so the favorites
  /// screen can reuse the standard infinite-scroll list-state pattern.
  Future<({List<FixedListing> listings, bool hasMore})>
      fetchFavoriteListingsPaginated({
    required String accessToken,
    int page = 1,
    int pageSize = 20,
  }) async {
    final response = await _client.get(
      '/listings/fixed/favorites/?page=$page&page_size=$pageSize',
    );

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return (listings: <FixedListing>[], hasMore: false);
      final results = decoded['results'] as List<dynamic>;
      return (
        listings: results
            .cast<Map<String, dynamic>>()
            .map((e) => FixedListing.fromJson(e))
            .toList(),
        hasMore: decoded['next'] != null,
      );
    } else if (response.statusCode == 401) {
      throw Exception('الجلسة منتهية، سجّل دخولاً من جديد');
    } else {
      throw Exception('فشل جلب المفضلة');
    }
  }

  Future<List<FixedListing>> fetchSimilarListings({
    required String accessToken,
    required int listingId,
    int limit = 10,
  }) async {
    final response =
        await _client.get('/listings/fixed/$listingId/similar/?limit=$limit');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is! List) throw Exception('فشل جلب المنتجات المشابهة');
      return decoded
          .cast<Map<String, dynamic>>()
          .map((e) => FixedListing.fromJson(e))
          .toList();
    } else if (response.statusCode == 401) {
      throw Exception('الجلسة منتهية، سجّل دخولاً من جديد');
    } else {
      throw Exception('فشل جلب المنتجات المشابهة');
    }
  }

  // Multipart (image upload) endpoints below are kept on the raw http
  // client directly — ApiClient's silent-refresh-and-retry only knows how
  // to replay a plain JSON body, not resend an already-streamed file.

  Future<int> createItem({
    required String accessToken,
    required String title,
    required String description,
    required int categoryId,
    required String condition,
    required int quantity,
    required List<XFile> images,
    String packageSize = 'medium',
    int warrantyDays = 7,
    int? locationId,
    List<Map<String, dynamic>>? options,
    List<Map<String, dynamic>>? variants,
    Map<String, String>? abroadFields,
  }) async {
    final uri = Uri.parse('$baseUrl/items/');
    final request = http.MultipartRequest('POST', uri);

    request.headers['Authorization'] = 'Bearer $accessToken';

    request.fields['title'] = title;
    request.fields['description'] = description;
    request.fields['category'] = categoryId.toString();
    request.fields['condition'] = condition;
    request.fields['quantity'] = quantity.toString();
    request.fields['package_size'] = packageSize;
    request.fields['warranty_days'] = warrantyDays.toString();
    if (locationId != null) {
      request.fields['current_location_id'] = locationId.toString();
    }
    // Multipart carries strings only; the server json-decodes these two.
    // When options are present the server recomputes `quantity` from the
    // variants, so the plain field above is just a placeholder then.
    if (options != null && options.isNotEmpty) {
      request.fields['options'] = jsonEncode(options);
      request.fields['variants'] = jsonEncode(variants ?? const []);
    }
    // «يُشحن من الخارج» — انظر AbroadDraft.toFields.
    if (abroadFields != null) request.fields.addAll(abroadFields);

    for (final image in images) {
      final bytes = await image.readAsBytes();
      request.files.add(
        http.MultipartFile.fromBytes('images', bytes, filename: image.name),
      );
    }

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode == 201 || response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final data = body['data'] ?? body;
      return data['id'] as int;
    } else {
      final body = response.body;
      try {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final msg = json['message'] ?? json['detail'] ?? json.values.first;
        throw Exception(msg.toString());
      } catch (e) {
        if (e is Exception) rethrow;
        throw Exception('فشل رفع المنتج [${response.statusCode}]');
      }
    }
  }

  Future<void> createFixedListing({
    required String accessToken,
    required int itemId,
    required double price,
    required double depositPercentage,
  }) async {
    final uri = Uri.parse('$baseUrl/items/$itemId/create_fixed_listing/');
    final request = http.MultipartRequest('POST', uri);

    request.headers['Authorization'] = 'Bearer $accessToken';
    request.fields['price'] = price.toString();
    request.fields['deposit_percentage'] = depositPercentage.toString();

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode != 201 && response.statusCode != 200) {
      throw Exception('فشل نشر المنتج للبيع');
    }
  }

  Future<void> updateFixedListing({
    required String accessToken,
    required int itemId,
    required double price,
    double? originalPrice,
  }) async {
    final uri = Uri.parse('$baseUrl/items/$itemId/update_fixed_listing/');
    final request = http.MultipartRequest('PATCH', uri);

    request.headers['Authorization'] = 'Bearer $accessToken';
    request.fields['price'] = price.toString();
    // يُرسل دائماً: فارغاً حين لا خصم، فيمحو الخادم السعر قبل الخصم القديم.
    // إغفاله كان يُبقي خصماً أزاله البائع، أو يرفض رفع السعر فوقه.
    request.fields['original_price'] = originalPrice?.toString() ?? '';

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode != 200 && response.statusCode != 202) {
      final body = response.body;
      try {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final msg = json['message'] ?? json['detail'] ?? json.values.first;
        throw Exception(msg.toString());
      } catch (e) {
        if (e is Exception) rethrow;
        throw Exception('فشل تحديث السعر [${response.statusCode}]');
      }
    }
  }

  /// كل منتجاتي من `/items/mine/`: كل الصفحات، بلا المحذوفة. كان الجلب من
  /// قائمة الزوار يقرأ أول 20 فقط ويُرجع المحذوف معها.
  ///
  /// [onPage] يُستدعى بما وصل حتى الآن كلما بقيت صفحات بعده، ليعرض المتجر
  /// الكبير أول مئة منتج دون انتظار الباقي.
  Future<List<Product>> fetchMyItems({
    required String accessToken,
    required int ownerId,
    void Function(List<Product> soFar)? onPage,
  }) async {
    final all = <Product>[];
    String? path = '/items/mine/?page_size=100';
    // سقف يحمي من حلقة لا تنتهي إن أعاد الخادم رابطاً خاطئاً: 30 × 100.
    for (var guard = 0; path != null && guard < 30; guard++) {
      final response = await _client.get(path);
      if (response.statusCode != 200) {
        throw Exception('فشل جلب منتجاتي');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      all.addAll((data['results'] as List<dynamic>)
          .map((item) => Product.fromJson(item as Map<String, dynamic>)));
      path = nextPagePath(data['next'] as String?);
      if (path != null) onPage?.call(List.of(all));
    }
    return all;
  }

  /// إيقاف منتج بسعر ثابت عن العرض أو إعادته، ويبقى سعره.
  Future<({bool success, String message})> setPaused({
    required int itemId,
    required bool paused,
  }) async {
    final response = await _client.post(
      '/items/$itemId/set_paused/',
      body: {'paused': paused},
    );
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final ok = response.statusCode == 200 && data['success'] == true;
      return (
        success: ok,
        message: data['message']?.toString() ??
            (ok ? 'تم' : 'تعذّر تغيير حالة المنتج'),
      );
    } catch (_) {
      return (success: false, message: 'تعذّر تغيير حالة المنتج');
    }
  }

  Future<void> createAuction({
    required String accessToken,
    required int itemId,
    required double startingPrice,
    required double minimumIncrement,
    required double bidDeposit,
    required DateTime startTime,
    required DateTime endTime,
  }) async {
    final uri = Uri.parse('$baseUrl/items/$itemId/create_auction/');
    final request = http.MultipartRequest('POST', uri);

    request.headers['Authorization'] = 'Bearer $accessToken';
    request.fields['starting_price'] = startingPrice.toString();
    request.fields['minimum_increment'] = minimumIncrement.toString();
    request.fields['bid_deposit'] = bidDeposit.toString();
    request.fields['start_time'] = startTime.toUtc().toIso8601String();
    request.fields['end_time'] = endTime.toUtc().toIso8601String();

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode != 201 && response.statusCode != 200) {
      // سبب الرفض كما قاله الخادم (أقل سعر افتتاحي، أقل زيادة...).
      String? reason;
      try {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        reason = body['message'] as String?;
      } catch (_) {}
      throw Exception(reason ?? 'فشل إنشاء المزاد');
    }
  }

  Future<void> updateAuction({
    required String accessToken,
    required int itemId,
    required int auctionId,
    required double startingPrice,
    required double minimumIncrement,
    required double bidDeposit,
    required DateTime startTime,
    required DateTime endTime,
  }) async {
    final uri =
        Uri.parse('$baseUrl/items/$itemId/update_auction/$auctionId/');
    final request = http.MultipartRequest('POST', uri);

    request.headers['Authorization'] = 'Bearer $accessToken';
    request.fields['starting_price'] = startingPrice.toString();
    request.fields['minimum_increment'] = minimumIncrement.toString();
    request.fields['bid_deposit'] = bidDeposit.toString();
    request.fields['start_time'] = startTime.toUtc().toIso8601String();
    request.fields['end_time'] = endTime.toUtc().toIso8601String();

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode != 200 && response.statusCode != 201) {
      final body = response.body;
      try {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final msg = json['message'] ?? json['detail'] ?? json.values.first;
        throw Exception(msg.toString());
      } catch (e) {
        if (e is Exception) rethrow;
        throw Exception('فشل تعديل المزاد [${response.statusCode}]');
      }
    }
  }

  Future<List<Product>> fetchItemsByStoreUsername({
    required String accessToken,
    required String username,
  }) async {
    final products = <Product>[];
    // الخادم يعطي 100 في الصفحة ويسمّي التالية؛ خادم أقدم يعطي الكل مرّة.
    for (int? page = 1; page != null && page <= 20;) {
      final response = await _client.get(
          '/stores/public/$username/items/?include_transferred=true&page=$page');
      if (response.statusCode != 200) {
        if (products.isNotEmpty) break;
        throw Exception('فشل جلب منتجات المتجر');
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      products.addAll(((body['data'] ?? []) as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map(Product.fromJson));
      page = body['next_page'] as int?;
    }
    return products;
  }

  /// Items from stores the current user follows (home feed).
  Future<List<Product>> fetchFollowingItems({
    required String accessToken,
  }) async {
    final response = await _client.get('/stores/following-items/');
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final data = (body['data'] ?? []) as List<dynamic>;
      return data
          .cast<Map<String, dynamic>>()
          .map((e) => Product.fromJson(e))
          .toList();
    }
    return [];
  }

  Future<({List<FixedListing> listings, bool hasMore})>
      fetchFixedListingsPaginated({
    required String accessToken,
    int page = 1,
    int pageSize = 20,
    FilterParams filters = FilterParams.empty,
    String? search,
    Map<String, String> extra = const {},
  }) async {
    final params = <String, String>{
      'page': '$page',
      'page_size': '$pageSize',
    };
    params.addAll(filters.toQueryParams());
    if (search != null && search.isNotEmpty) params['search'] = search;
    params.addAll(extra);

    final response =
        await _client.get('/listings/fixed/?${Uri(queryParameters: params).query}');

    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw Exception('فشل جلب العروض');
      final results = decoded['results'] as List<dynamic>;
      return (
        listings: results
            .cast<Map<String, dynamic>>()
            .map((e) => FixedListing.fromJson(e))
            .toList(),
        hasMore: decoded['next'] != null,
      );
    } else if (response.statusCode == 401) {
      throw Exception('الجلسة منتهية، سجّل دخولاً من جديد');
    } else {
      throw Exception('فشل جلب العروض');
    }
  }

  Future<void> updateItem({
    required String accessToken,
    required int itemId,
    required String title,
    required String description,
    required int categoryId,
    required String condition,
    required int quantity,
    String packageSize = 'medium',
    int warrantyDays = 7,
    int? locationId,
    List<XFile> newImages = const [],
    List<int> removeImageIds = const [],
    List<Map<String, dynamic>>? options,
    List<Map<String, dynamic>>? variants,
    Map<String, String>? abroadFields,
  }) async {
    final uri = Uri.parse('$baseUrl/items/$itemId/');
    final request = http.MultipartRequest('PATCH', uri);

    request.headers['Authorization'] = 'Bearer $accessToken';

    request.fields['title'] = title;
    request.fields['description'] = description;
    request.fields['category'] = categoryId.toString();
    request.fields['condition'] = condition;
    request.fields['quantity'] = quantity.toString();
    request.fields['package_size'] = packageSize;
    request.fields['warranty_days'] = warrantyDays.toString();
    if (locationId != null) {
      request.fields['current_location_id'] = locationId.toString();
    }
    if (removeImageIds.isNotEmpty) {
      request.fields['remove_image_ids'] = removeImageIds.join(',');
    }
    // Options and the variant table always travel together (the server
    // rejects one without the other). `options: []` turns options off — the
    // server then collapses stock into a single default variant holding
    // `quantity`. Omit both to leave the item's options untouched.
    if (options != null) {
      request.fields['options'] = jsonEncode(options);
      request.fields['variants'] = jsonEncode(variants ?? const []);
    }
    if (abroadFields != null) request.fields.addAll(abroadFields);

    for (final image in newImages) {
      final bytes = await image.readAsBytes();
      request.files.add(
        http.MultipartFile.fromBytes('images', bytes, filename: image.name),
      );
    }

    final streamedResponse = await ApiClient.instance.sendMultipart(request);
    final response = await http.Response.fromStream(streamedResponse);

    if (response.statusCode != 200 && response.statusCode != 202) {
      final body = response.body;
      try {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final msg = json['message'] ?? json['detail'] ?? json.values.first;
        throw Exception(msg.toString());
      } catch (e) {
        if (e is Exception) rethrow;
        throw Exception('فشل تعديل المنتج [${response.statusCode}]');
      }
    }
  }

  Future<void> deleteItem({
    required String accessToken,
    required int itemId,
  }) async {
    final response = await _client.delete('/items/$itemId/');

    if (response.statusCode != 204 && response.statusCode != 200) {
      // الخادم يقول لماذا: «وعليه مزايدات»، «عليه طلب لم يكتمل». كان
      // كل رفض يصير «فشل حذف المنتج» فلا يعرف البائع ما يفعل.
      String? reason;
      try {
        final data = jsonDecode(response.body);
        if (data is Map) reason = (data['message'] ?? data['detail'])?.toString();
      } catch (_) {}
      throw Exception(
          reason == null || reason.isEmpty ? 'فشل حذف المنتج' : reason);
    }
  }

  Future<void> setFavorite({
    required String accessToken,
    required int itemId,
    required bool favorited,
  }) async {
    final path = favorited ? 'favorite' : 'unfavorite';
    final response = await _client.post('/items/$itemId/$path/');

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw Exception(favorited ? 'فشل إضافة المنتج للمفضلة' : 'فشل إزالة المنتج من المفضلة');
    }
  }
}

/// رابط الصفحة التالية كما يعيده الخادم (عنوان كامل) محوّلاً إلى مسار يقبله
/// ApiClient، أو null حين لا صفحة بعدها.
String? nextPagePath(String? next) {
  if (next == null || next.isEmpty) return null;
  final uri = Uri.parse(next);
  final base = Uri.parse(ApiConfig.baseUrl).path;
  var path = uri.path;
  if (base.isNotEmpty && path.startsWith(base)) {
    path = path.substring(base.length);
  }
  if (!path.startsWith('/')) path = '/$path';
  return uri.hasQuery ? '$path?${uri.query}' : path;
}

class HomeRecommendations {
  final List<FixedListing> listings;
  final bool hasMore;
  final bool personalized;
  final List<int> topCategoryIds;
  const HomeRecommendations({
    required this.listings,
    required this.hasMore,
    required this.personalized,
    required this.topCategoryIds,
  });

  static const empty = HomeRecommendations(
      listings: [], hasMore: false, personalized: false, topCategoryIds: []);
}
