import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../models/live_session.dart';
import '../models/live_comment.dart';
import '../models/live_session_viewer.dart';
import '../config/api_config.dart';
import '../utils/error_text.dart';
import 'api_client.dart';

/// Talks to the Django backend's live-shopping endpoints
/// (/api/live-sessions/...). Video/audio itself goes straight between the
/// phone and our media server (see LiveMediaClient; this service only
/// fetches the credentials for it) — what is here is discovery, lifecycle,
/// product queue/show, reservation, likes, and comments. Real-time fan-out
/// (viewer count, now-showing changes, new reservations/comments) arrives
/// over the ws/live/ socket for a session, connected directly by the screens (see
/// LiveBroadcastScreen/LiveViewerScreen), same pattern as the existing
/// auction/chat WebSocket screens.
class LiveSessionService {
  static const String baseUrl = ApiConfig.baseUrl;
  final _client = ApiClient.instance;

  Future<({List<LiveSession> sessions, bool hasMore})> fetchLiveSessions({
    required String accessToken,
    String ordering = '-current_viewer_count',
    String? status,
    int page = 1,
  }) async {
    final queryParams = <String, String>{
      'ordering': ordering,
      'page': page.toString(),
    };
    if (status != null && status.isNotEmpty) queryParams['status'] = status;

    final response = await _client
        .get('/live-sessions/?${Uri(queryParameters: queryParams).query}');

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final results = data['results'] as List<dynamic>;
      return (
        sessions: results
            .map((e) => LiveSession.fromJson(e as Map<String, dynamic>))
            .toList(),
        hasMore: data['next'] != null,
      );
    }
    throw Exception('فشل جلب البثوث المباشرة');
  }

  Future<LiveSession> fetchLiveSessionDetail({
    required String accessToken,
    required int sessionId,
  }) async {
    final response = await _client.get('/live-sessions/$sessionId/');
    if (response.statusCode == 200) {
      return LiveSession.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    }
    throw Exception('فشل جلب تفاصيل البث');
  }

  /// The current user's own sessions (any status) — used to detect an
  /// already-live session so the owner can resume its control screen
  /// instead of accidentally starting a second one.
  Future<List<LiveSession>> fetchMySessions({required String accessToken}) async {
    final response = await _client.get('/live-sessions/my_sessions/');
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final results = body['results'] as List<dynamic>;
      return results.map((e) => LiveSession.fromJson(e as Map<String, dynamic>)).toList();
    }
    throw Exception('فشل جلب بثوثك');
  }

  Future<({bool success, String message, LiveSession? session})> createLiveSession({
    required String accessToken,
    required String title,
    String description = '',
    required bool startImmediately,
  }) async {
    final response = await _client.post(
      '/live-sessions/',
      body: {
        'title': title,
        'description': description,
        'start_immediately': startImmediately,
      },
    );

    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final success = response.statusCode == 201 && (body['success'] as bool? ?? false);
      return (
        success: success,
        message: body['message'] as String? ?? (success ? 'تم إنشاء البث' : 'فشل إنشاء البث'),
        session: success ? LiveSession.fromJson(body['data'] as Map<String, dynamic>) : null,
      );
    } catch (_) {
      return (success: false, message: 'استجابة غير متوقّعة من الخادم', session: null);
    }
  }

  Future<({bool success, String message, LiveSession? session})> _postAction({
    required String accessToken,
    required int sessionId,
    required String path,
  }) async {
    final response = await _client.post('/live-sessions/$sessionId/$path/');
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final success = response.statusCode == 200 && (body['success'] as bool? ?? false);
      return (
        success: success,
        message: body['message'] as String? ?? '',
        session: (success && body['data'] != null)
            ? LiveSession.fromJson(body['data'] as Map<String, dynamic>)
            : null,
      );
    } catch (_) {
      return (success: false, message: 'استجابة غير متوقّعة من الخادم', session: null);
    }
  }

  Future<({bool success, String message, LiveSession? session})> goLive({
    required String accessToken,
    required int sessionId,
  }) =>
      _postAction(accessToken: accessToken, sessionId: sessionId, path: 'go_live');

  Future<({bool success, String message, LiveSession? session})> endSession({
    required String accessToken,
    required int sessionId,
  }) =>
      _postAction(accessToken: accessToken, sessionId: sessionId, path: 'end-session');

  /// ما حقّقه البث لصاحبه بعد إنهائه. null إن تعذّر.
  Future<Map<String, dynamic>?> fetchSummary({required int sessionId}) async {
    final response = await _client.get('/live-sessions/$sessionId/summary/');
    if (response.statusCode != 200) return null;
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return body['data'] as Map<String, dynamic>?;
  }

  Future<({bool success, String message, LiveSession? session})> cancelSession({
    required String accessToken,
    required int sessionId,
  }) =>
      _postAction(accessToken: accessToken, sessionId: sessionId, path: 'cancel-session');

  /// Credentials to publish ('publisher', store owner) or watch
  /// ('subscriber'). Short-lived and tied to the caller's account, so they
  /// are fetched when a screen opens rather than cached anywhere.
  Future<LiveStreamCredentials> fetchStreamCredentials({
    required String accessToken,
    required int sessionId,
    required String role,
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/join-token/',
      body: {'role': role},
    );
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return LiveStreamCredentials.fromJson(body['data'] as Map<String, dynamic>);
    }
    if (response.statusCode == 503) {
      // The media server is down or unconfigured — nothing the viewer can
      // retry their way out of, so say so instead of "try again".
      throw Exception('البث المباشر غير متاح حالياً');
    }
    throw Exception('تعذّر الحصول على إذن البث');
  }

  Future<List<LiveCatalogEntry>> fetchCatalog({
    required String accessToken,
    required int sessionId,
  }) async {
    final response = await _client.get('/live-sessions/$sessionId/catalog/');
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final results = body['data'] as List<dynamic>;
      return results
          .map((e) => LiveCatalogEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception('فشل جلب منتجاتك');
  }

  /// One-tap show for an item already in the owner's catalog — price/deposit
  /// are pulled automatically from its listing unless overridden.
  Future<({bool success, String message})> showItem({
    required String accessToken,
    required int sessionId,
    required int itemId,
    double? price,
    double? depositAmount,
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/show-item/',
      body: {
        'item_id': itemId,
        'price': ?price,
        'deposit_amount': ?depositAmount,
      },
    );
    return _parseSuccessMessage(response);
  }

  /// Show a product that was never added to the app before — creates a
  /// minimal backing Item automatically, no separate "add product" step.
  Future<({bool success, String message})> quickShow({
    required String accessToken,
    required int sessionId,
    required String title,
    required double price,
    required double depositAmount,
    int quantity = 1,
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/quick-show/',
      body: {
        'title': title,
        'price': price,
        'deposit_amount': depositAmount,
        'quantity': quantity,
      },
    );
    return _parseSuccessMessage(response);
  }

  /// Starts a 2-minute live auction — same one-tap spirit as quickShow, but
  /// viewers bid (via AuctionService.placeBid) instead of instantly
  /// reserving. Settlement is the exact same auction machinery as any other
  /// auction; only the resulting winner Reservation and the live broadcast
  /// overlay are specific to being started from a live session.
  Future<({bool success, String message, LiveAuction? auction})> quickAuction({
    required String accessToken,
    required int sessionId,
    required String title,
    required double startingPrice,
    required double minimumIncrement,
    required double bidDeposit,
    int quantity = 1,
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/quick-auction/',
      body: {
        'title': title,
        'starting_price': startingPrice,
        'minimum_increment': minimumIncrement,
        'bid_deposit': bidDeposit,
        'quantity': quantity,
      },
    );

    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final success = response.statusCode == 201 && (body['success'] as bool? ?? false);
      return (
        success: success,
        message: body['message'] as String? ?? (success ? 'تم بدء المزاد' : 'فشل بدء المزاد'),
        auction: success ? LiveAuction.fromJson(body['data'] as Map<String, dynamic>) : null,
      );
    } catch (_) {
      return (success: false, message: 'استجابة غير متوقّعة من الخادم', auction: null);
    }
  }

  // Multipart image upload — kept on the raw http client directly (see
  // note in review_service.dart for why).

  /// Reserve the item currently 'now showing' — deposit is charged
  /// immediately, and [screenshotBytes] (captured from the live video frame
  /// on the viewer's device, always PNG) is attached as dispute-resolution
  /// evidence. Takes raw bytes rather than an XFile so there's no risk of
  /// double-reading a wrapper whose name/mimeType metadata isn't guaranteed
  /// to propagate into the multipart part Django expects as a real file.
  Future<LiveReserveResult> reserveItem({
    required String accessToken,
    required int sessionId,
    required int queueItemId,
    required int quantity,
    required Uint8List screenshotBytes,
    int? deliveryLocationId,
    bool payInFull = false,
  }) async {
    final uri = Uri.parse('$baseUrl/live-sessions/$sessionId/reserve/');
    final request = http.MultipartRequest('POST', uri);
    request.headers['Authorization'] = 'Bearer $accessToken';
    request.fields['queue_item_id'] = queueItemId.toString();
    request.fields['quantity'] = quantity.toString();
    // يؤكّد للخادم أن المشتري رأى الثمن كاملاً مستحقاً الآن، لا العربون.
    if (payInFull) request.fields['pay_in_full'] = 'true';
    if (deliveryLocationId != null) {
      request.fields['delivery_location_id'] = deliveryLocationId.toString();
    }

    request.files.add(http.MultipartFile.fromBytes(
      'screenshot',
      screenshotBytes,
      filename: 'live_reservation_${DateTime.now().millisecondsSinceEpoch}.png',
      contentType: MediaType('image', 'png'),
    ));

    try {
      final streamedResponse = await ApiClient.instance.sendMultipart(request);
      final response = await http.Response.fromStream(streamedResponse);
      return LiveReserveResult.parse(response.statusCode, response.body);
    } catch (e) {
      // انقطاع أو مهلة: يُقال للمشتري، لا يبقى الزر يدور إلى الأبد.
      return LiveReserveResult(success: false, message: errorText(e));
    }
  }

  Future<({bool success, int likesCount})> likeSession({
    required String accessToken,
    required int sessionId,
  }) =>
      _postLike(accessToken: accessToken, sessionId: sessionId, path: 'like');

  Future<({bool success, int likesCount})> unlikeSession({
    required String accessToken,
    required int sessionId,
  }) =>
      _postLike(accessToken: accessToken, sessionId: sessionId, path: 'unlike');

  Future<({bool success, int likesCount})> _postLike({
    required String accessToken,
    required int sessionId,
    required String path,
  }) async {
    final response = await _client.post('/live-sessions/$sessionId/$path/');
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return (
        success: response.statusCode == 200 && (body['success'] as bool? ?? false),
        likesCount: body['likes_count'] as int? ?? 0,
      );
    } catch (_) {
      return (success: false, likesCount: 0);
    }
  }

  Future<List<LiveComment>> fetchComments({
    required String accessToken,
    required int sessionId,
  }) async {
    final response = await _client.get('/live-sessions/$sessionId/comments/');
    if (response.statusCode == 200) {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final results = body['data'] as List<dynamic>;
      return results
          .map((e) => LiveComment.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    throw Exception('فشل جلب التعليقات');
  }

  Future<({bool success, String message})> postComment({
    required String accessToken,
    required int sessionId,
    required String content,
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/comments/',
      body: {'content': content},
    );
    return _parseSuccessMessage(response);
  }

  /// قلوب طائرة: عدد النقرات منذ آخر دفعة. لا يُنتظر ولا يُعاد عند الفشل —
  /// قلب ضائع لا يستحقّ إزعاج المشاهد.
  Future<void> sendHearts({required int sessionId, required int count}) async {
    try {
      await _client.post('/live-sessions/$sessionId/hearts/', body: {'count': count});
    } catch (_) {}
  }

  /// يثبّت تعليقاً أعلى التعليقات لكل المشاهدين (التاجر والمشرفون).
  Future<bool> pinComment({required int sessionId, required int commentId}) async {
    final response = await _client.post('/live-sessions/$sessionId/pin-comment/',
        body: {'comment_id': commentId});
    return response.statusCode == 200;
  }

  Future<bool> unpinComment({required int sessionId}) async {
    final response = await _client.delete('/live-sessions/$sessionId/pin-comment/');
    return response.statusCode == 200;
  }

  Future<({bool success, String message})> deleteComment({
    required String accessToken,
    required int sessionId,
    required int commentId,
  }) async {
    final response = await _client.delete('/live-sessions/$sessionId/comments/$commentId/');
    return _parseSuccessMessage(response);
  }

  /// Paginated, searchable list of signed-in users who have watched this
  /// session — store owner or a session moderator only.
  Future<({List<LiveSessionViewer> viewers, bool hasMore})> fetchViewers({
    required String accessToken,
    required int sessionId,
    String search = '',
    bool activeOnly = false,
    int page = 1,
  }) async {
    final queryParams = <String, String>{'page': page.toString()};
    if (search.isNotEmpty) queryParams['search'] = search;
    if (activeOnly) queryParams['active_only'] = 'true';

    final response = await _client.get(
      '/live-sessions/$sessionId/viewers/?${Uri(queryParameters: queryParams).query}',
    );
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final results = data['results'] as List<dynamic>;
      return (
        viewers: results
            .map((e) => LiveSessionViewer.fromJson(e as Map<String, dynamic>))
            .toList(),
        hasMore: data['next'] != null,
      );
    }
    throw Exception('فشل جلب قائمة المشاهدين');
  }

  /// Bans a viewer from this session only (see backend LiveSessionBan
  /// docstring) — they can no longer comment here or reconnect to its
  /// WebSocket room. Store owner or a session moderator.
  Future<({bool success, String message})> banViewer({
    required String accessToken,
    required int sessionId,
    required int userId,
    String reason = '',
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/bans/',
      body: {'user_id': userId, 'reason': reason},
    );
    return _parseSuccessMessage(response);
  }

  Future<({bool success, String message})> unbanViewer({
    required String accessToken,
    required int sessionId,
    required int userId,
  }) async {
    final response = await _client.delete('/live-sessions/$sessionId/bans/$userId/');
    return _parseSuccessMessage(response);
  }

  /// Grants moderator powers (delete comments, ban/unban viewers) for this
  /// session only — store owner only.
  Future<({bool success, String message})> addModerator({
    required String accessToken,
    required int sessionId,
    required int userId,
  }) async {
    final response = await _client.post(
      '/live-sessions/$sessionId/moderators/',
      body: {'user_id': userId},
    );
    return _parseSuccessMessage(response);
  }

  Future<({bool success, String message})> removeModerator({
    required String accessToken,
    required int sessionId,
    required int userId,
  }) async {
    final response = await _client.delete('/live-sessions/$sessionId/moderators/$userId/');
    return _parseSuccessMessage(response);
  }

  ({bool success, String message}) _parseSuccessMessage(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final success = (response.statusCode == 200 || response.statusCode == 201) &&
          (body['success'] as bool? ?? false);

      // Prefer the field-level validation detail over the generic top-level
      // 'message' (e.g. "Validation failed") when present — it's what
      // actually explains why a request was rejected.
      final errorsDetail = _formatErrors(body['errors']);
      final message = errorsDetail ??
          body['message'] as String? ??
          (success ? 'تم بنجاح' : 'فشلت العملية');
      return (success: success, message: message);
    } catch (_) {
      return (success: false, message: 'استجابة غير متوقّعة من الخادم');
    }
  }

  String? _formatErrors(dynamic errors) {
    if (errors is Map && errors.isNotEmpty) {
      return errors.entries.map((e) {
        final value = e.value is List ? (e.value as List).join('، ') : e.value.toString();
        // The value alone: the key is an English field name.
        return value;
      }).join(' — ');
    }
    if (errors is String && errors.isNotEmpty) return errors;
    return null;
  }
}

/// جواب الحجز من البث.
///
/// [code] يميّز الخطأين اللذين لهما علاج في النافذة نفسها بدل رسالة:
/// `insufficient_balance` — شحن المحفظة، ومعه المستحق والرصيد وما ينقص؛
/// و`not_enough_stock` — تقليل الكمية، ومعه ما بقي.
class LiveReserveResult {
  final bool success;
  final String message;
  final String? code;

  /// المستحق الآن (العربون أو الثمن كاملاً) ورصيد المحفظة وما ينقصه.
  final double? required;
  final double? available;
  final double? missing;

  /// ما بقي من القطعة حين طُلب أكثر منه.
  final int? availableQuantity;

  const LiveReserveResult({
    required this.success,
    required this.message,
    this.code,
    this.required,
    this.available,
    this.missing,
    this.availableQuantity,
  });

  bool get isShortOfMoney => code == 'insufficient_balance';
  bool get isShortOfStock => code == 'not_enough_stock';

  static double? _money(Object? v) => v == null ? null : double.tryParse(v.toString());

  factory LiveReserveResult.parse(int statusCode, String body) {
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      return const LiveReserveResult(
          success: false, message: 'استجابة غير متوقّعة من الخادم');
    }
    final success = (statusCode == 200 || statusCode == 201) &&
        (data['success'] as bool? ?? false);
    final code = data['code'] as String?;
    // تفاصيل الحقول تشرح الرفض أكثر من «بيانات غير صالحة»؛ أما الخطأ
    // المرمَّز فرسالته هي المقصودة.
    final errors = data['errors'];
    String? detail;
    if (code == null && errors is Map && errors.isNotEmpty) {
      detail = errors.values
          .map((v) => v is List ? v.join('، ') : v.toString())
          .join(' — ');
    }
    return LiveReserveResult(
      success: success,
      message: detail ??
          data['message'] as String? ??
          (success ? 'تم الحجز' : 'تعذّر الحجز'),
      code: code,
      required: _money(data['required']),
      available: _money(data['available']),
      missing: _money(data['missing']),
      availableQuantity: data['available_quantity'] as int?,
    );
  }
}
