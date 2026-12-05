import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../config/api_config.dart';
import '../../config/deep_link_config.dart';
import '../../models/live_comment.dart';
import '../../models/live_session.dart';
import '../../providers/auth_provider.dart';
import '../../providers/live_sessions_provider.dart';
import '../../services/api_client.dart';
import '../../services/auction_service.dart';
import '../../services/live_media_client.dart';
import '../../services/live_session_service.dart';
import '../../utils/auth_gate.dart';
import '../../services/notification_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/formatters.dart';
import '../../utils/share_helper.dart';
import '../../widgets/live/floating_hearts.dart';
import '../../widgets/live/live_activity_ticker.dart';
import '../../widgets/live/live_comments_panel.dart';
import '../../widgets/live/live_product_control_sheets.dart';
import '../../widgets/live/live_viewers_sheet.dart';
import '../reservations_screen.dart';
import '../wallet_screen.dart';
import '../../features/location/providers/location_provider.dart';
import '../../features/location/screens/location_picker_sheet.dart';
import '../../features/location/screens/add_edit_location_screen.dart';
import '../../utils/error_text.dart';
import '../../utils/bidi.dart';
import '../../widgets/system_nav_inset.dart';

/// How long a connected-but-silent WebRTC session is given to produce a
/// picture before the viewer is moved to HLS.
const _webrtcPictureGrace = Duration(seconds: 8);

/// Beyond this much cropping, `cover` loses more of the frame than the
/// black bars of `contain` cost — same threshold as the reels pager.
const _maxCoverCropFactor = 1.35;

/// Viewer screen: subscribes to the broadcaster's stream over WHEP (with
/// HLS as the fallback — see _fallBackToHls), shows the currently-showing
/// product with a one-tap Reserve button (captures the actual rendered
/// video frame as proof, charges the deposit immediately), live comments,
/// and likes. Real-time events arrive over the ws/live/ socket, same
/// connection pattern as StoreChatScreen/AuctionDetailsScreen.
/// الطريق الوحيد إلى [LiveViewerScreen] — يطلب الحساب أولاً.
///
/// المشاهدة تحتاج حساباً، وهذا قرار على الخادم لا في الواجهة: `_may_play`
/// في `core/live_hooks.py` يرفض أي رمز بلا مستخدم، لأن الحظر والعدّادات
/// و«من حجز أثناء البث» تفقد معناها إن استطاع المحظور أن يعود مجهولاً.
///
/// وقبل هذه الدالّة كان لكل مدخل سلوكه: بطاقة البث لا تفعل شيئاً عند الضغط
/// للضيف، وصورة المتجر البائث ورابط المشاركة يفتحان الشاشة فتسقط على
/// `accessToken!` فتُعرض رسالة Dart إنجليزية لمستخدم عربي. ثلاثة مداخل
/// وثلاثة سلوكيات، ولا واحد منها يطلب تسجيل الدخول.
Future<void> openLiveViewer(BuildContext context, int sessionId) async {
  if (!await requireAuth(context, reason: 'لمشاهدة البث المباشر')) return;
  if (!context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => LiveViewerScreen(sessionId: sessionId)),
  );
}

class LiveViewerScreen extends StatefulWidget {
  final int sessionId;
  const LiveViewerScreen({super.key, required this.sessionId});

  @override
  State<LiveViewerScreen> createState() => _LiveViewerScreenState();
}

class _LiveViewerScreenState extends State<LiveViewerScreen> with NavStrip {
  final _service = LiveSessionService();
  final _videoBoundaryKey = GlobalKey();

  LiveSession? _session;
  LiveSessionItem? _nowShowing;
  LiveAuction? _liveAuction;
  Timer? _auctionTicker;
  bool _isBidding = false;
  String? _loadError;
  bool _streamEnded = false;

  /// التاجر انقطع: الصورة متجمّدة والحجز موقوف حتى يعود (أو ينتهي البث).
  bool _sellerAway = false;

  LiveWatchConnection? _watch;
  final _remoteRenderer = RTCVideoRenderer();
  bool _hasWebrtcPicture = false;
  VideoPlayerController? _hlsController;
  Timer? _pictureTimeout;
  bool _triedHls = false;
  String? _mediaError;

  /// Bumped by every media restart. Each attempt captures it, and a
  /// callback from an attempt that has since been replaced does nothing:
  /// a late `onStream` from a torn-down connection must not put a dead
  /// renderer back on screen.
  int _mediaGen = 0;
  int _mediaAttempts = 0;
  Timer? _mediaRetryTimer;
  Timer? _mediaStallTimer;

  /// While on HLS, a WebRTC connection tried in the background. HLS runs
  /// seconds behind, which loses auctions, so the viewer is moved back the
  /// moment this one shows a picture — and HLS keeps playing until then.
  LiveWatchConnection? _probe;
  Timer? _probeTimer;
  int _probeAttempts = 0;

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  final List<LiveComment> _comments = [];
  LiveComment? _pinned;

  /// القلوب الطائرة: تُرسم فور النقر، وتُرسل للخادم دفعةً كل ثانيتين
  /// لا نقرةً نقرة — جمهورٌ ينقر بلا توقّف كان سيُغرق الخادم بالطلبات.
  final _heartsKey = GlobalKey<FloatingHeartsState>();
  final _tickerKey = GlobalKey<LiveActivityTickerState>();
  int _pendingHearts = 0;
  Timer? _heartsFlushTimer;

  /// يزداد مع كل مزايدة فيومض السعر: المزاد يُرى يتحرّك لا يُقرأ فقط.
  int _bidPulse = 0;

  static const _quickReplies = [
    'كم السعر؟', 'متوفر مقاسات؟', 'أريده 😍', 'يوصل لمحافظتي؟', '🔥🔥🔥', '👏👏',
  ];
  bool _isCapturing = false;
  int _reserveCooldownSeconds = 0;
  Timer? _cooldownTimer;
  bool _banned = false;

  /// [openLiveViewer] يضمن وجود حساب قبل الوصول إلى هنا؛ وهذا الاحتياط
  /// لئلّا تُعرض رسالة Dart إنجليزية لو انتهت الجلسة أثناء المشاهدة.
  String get _accessToken => context.read<AuthProvider>().accessToken ?? '';
  int? get _currentUserId => context.read<AuthProvider>().user?.id;
  String? get _currentUsername => context.read<AuthProvider>().user?.username;

  @override
  void initState() {
    super.initState();
    // البثّ لا تلمسه يد: التاجر يتكلّم أمام الكاميرا والمشاهد يتفرّج،
    // فبلا هذا يطفئ النظام الشاشة بعد مهلة السكون (30 ثانية على كثير من
    // الهواتف). وانطفاؤها عند التاجر يوقف الكاميرا فينقطع البثّ عن الجميع.
    WakelockPlus.enable();
    _init();
  }

  Future<void> _init() async {
    if (_accessToken.isEmpty) {
      setState(() => _loadError = 'يجب تسجيل الدخول لمشاهدة البث المباشر');
      return;
    }
    try {
      final session = await _service.fetchLiveSessionDetail(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
      );
      if (!mounted) return;
      setState(() {
        _session = session;
        _sellerAway = session.sellerAway;
        _pinned = session.pinnedComment;
        _nowShowing = session.currentNowShowing;
        _liveAuction = session.currentLiveAuction;
      });
      if (_liveAuction != null) _startAuctionTicker();
    } catch (e) {
      if (mounted) setState(() => _loadError = errorText(e));
      return;
    }

    _connectWebSocket();
    _loadComments();
    await _initMedia();
  }

  /// There is a picture when either road arrives: WebRTC's track, or the
  /// HLS fallback's first frame. Everything that needs video — the
  /// Reserve screenshot above all — asks this and not which transport won.
  bool get _videoReady =>
      _hasWebrtcPicture || (_hlsController?.value.isInitialized ?? false);

  bool get _mediaStopped => !mounted || _streamEnded || _banned;

  Future<LiveStreamCredentials> _freshCredentials() async {
    // Every attempt re-fetches: the token inside the URLs is checked by SRS
    // on each play, and the one from the first attempt may have expired.
    await ApiClient.instance.freshAccessToken();
    return _service.fetchStreamCredentials(
      accessToken: _accessToken,
      sessionId: widget.sessionId,
      role: 'subscriber',
    );
  }

  Future<void> _initMedia() async {
    final gen = _mediaGen;
    final LiveStreamCredentials credentials;
    try {
      credentials = await _freshCredentials();
    } catch (e) {
      // No credentials means no stream by either road, so there is nothing
      // to fall back to — but a phone that lost its signal gets them back
      // once the signal returns, so keep asking.
      if (_mediaStopped || gen != _mediaGen) return;
      setState(() => _mediaError = _mediaErrorText(e));
      _scheduleMediaRetry();
      return;
    }
    if (_mediaStopped || gen != _mediaGen) return;

    await _remoteRenderer.initialize();
    try {
      final watch = await LiveWatchConnection.watch(
        credentials,
        onStream: (stream) {
          if (_mediaStopped || gen != _mediaGen) return;
          _pictureTimeout?.cancel();
          _mediaAttempts = 0;
          setState(() {
            _remoteRenderer.srcObject = stream;
            _hasWebrtcPicture = true;
            _mediaError = null;
          });
        },
        onState: (state) => _onWatchState(state, gen, credentials),
      );
      // Also when it already failed over to HLS while the offer was in
      // flight: that path disposed of `_watch` before this one was set.
      if (_mediaStopped || gen != _mediaGen || _triedHls) {
        await watch.dispose();
        return;
      }
      _watch = watch;
      // A completed handshake is not a picture: carrier networks here
      // routinely finish ICE and then drop the media. Rather than leave a
      // spinner forever, take the slow road once the grace period passes.
      _pictureTimeout = Timer(_webrtcPictureGrace, () {
        if (gen == _mediaGen && !_hasWebrtcPicture) _fallBackToHls(credentials);
      });
    } catch (_) {
      if (gen == _mediaGen) await _fallBackToHls(credentials);
    }
  }

  /// A connection that never showed a picture is this network refusing
  /// WebRTC: HLS. One that was showing it and then dropped is a lost
  /// signal: try WebRTC again, because HLS is seconds behind for the rest
  /// of the broadcast. And while the seller is away there is nothing to
  /// connect to at all; `seller_back` restarts the picture.
  void _onWatchState(
      LiveMediaState state, int gen, LiveStreamCredentials credentials) {
    if (_mediaStopped || gen != _mediaGen) return;
    switch (state) {
      case LiveMediaState.live:
        _mediaStallTimer?.cancel();
        break;
      case LiveMediaState.reconnecting:
        // Often ICE recovers on its own; give it a moment first.
        _mediaStallTimer?.cancel();
        _mediaStallTimer = Timer(_mediaStallGrace, () {
          if (gen == _mediaGen) {
            _onWatchState(LiveMediaState.failed, gen, credentials);
          }
        });
        break;
      case LiveMediaState.failed:
        _mediaStallTimer?.cancel();
        if (_sellerAway) {
          _watch?.dispose();
          _watch = null;
        } else if (_hasWebrtcPicture) {
          _scheduleMediaRetry();
        } else {
          _fallBackToHls(credentials);
        }
        break;
      case LiveMediaState.connecting:
        break;
    }
  }

  static const _mediaStallGrace = Duration(seconds: 5);

  /// Tears down whatever is playing and starts over from fresh credentials,
  /// WebRTC first.
  Future<void> _restartMedia() async {
    if (_mediaStopped) return;
    _mediaGen++;
    _mediaRetryTimer?.cancel();
    _mediaStallTimer?.cancel();
    _pictureTimeout?.cancel();
    _stopProbe();
    final watch = _watch;
    final hls = _hlsController;
    _watch = null;
    setState(() {
      _hlsController = null;
      _hasWebrtcPicture = false;
      _triedHls = false;
      _mediaError = null;
    });
    await watch?.dispose();
    hls?.removeListener(_onHlsValue);
    await hls?.dispose();
    await _initMedia();
  }

  /// Backs off to 30s while attempts keep failing. No cap: the screen
  /// stops trying when the stream ends or the viewer leaves.
  void _scheduleMediaRetry() {
    if (_mediaStopped) return;
    _mediaRetryTimer?.cancel();
    _mediaAttempts++;
    final delaySeconds = [2, 4, 8, 16, 30][(_mediaAttempts - 1).clamp(0, 4)];
    _mediaRetryTimer = Timer(Duration(seconds: delaySeconds), _restartMedia);
  }

  /// HLS runs several seconds behind live, which is a real cost during a
  /// two-minute auction — but a viewer who sees nothing cannot bid at all,
  /// so late beats blank. Entered once per attempt: whichever of the
  /// handshake failing and the grace period expiring comes first. From
  /// there [_scheduleProbe] keeps trying to get back onto WebRTC.
  Future<void> _fallBackToHls(LiveStreamCredentials credentials) async {
    final gen = _mediaGen;
    final url = credentials.hlsUrl;
    if (_triedHls || _mediaStopped) return;
    _triedHls = true;
    _pictureTimeout?.cancel();
    _mediaStallTimer?.cancel();
    await _watch?.dispose();
    _watch = null;

    if (url == null || url.isEmpty) {
      if (!_mediaStopped && gen == _mediaGen) {
        setState(() => _mediaError = 'تعذّر الاتصال بالبث');
        _scheduleMediaRetry();
      }
      return;
    }

    // Nothing to add to the request: the token is in the playlist URL, and
    // the server writes it into every segment line of the playlist it
    // returns (core/live_hooks.HlsPlaylistView in the backend), so the
    // player carries it onward by itself. Passing it as an httpHeaders
    // entry instead was tried and reverted — AVFoundation does not
    // dependably repeat a request header on segment fetches.
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    try {
      await controller.initialize();
      await controller.play();
    } catch (_) {
      await controller.dispose();
      if (!_mediaStopped && gen == _mediaGen) {
        // While the seller is away there is no stream to play; the overlay
        // already says why, and seller_back restarts this.
        if (!_sellerAway) setState(() => _mediaError = 'تعذّر تشغيل البث على هذه الشبكة');
        _scheduleMediaRetry();
      }
      return;
    }
    if (_mediaStopped || gen != _mediaGen) {
      await controller.dispose();
      return;
    }
    controller.addListener(_onHlsValue);
    _mediaAttempts = 0;
    setState(() {
      _hlsController = controller;
      _hasWebrtcPicture = false;
      _mediaError = null;
    });
    _probeAttempts = 0;
    _scheduleProbe();
  }

  /// A playlist whose token expired, or a network that dropped for longer
  /// than the player's buffer, surfaces here as an error and nowhere else.
  void _onHlsValue() {
    final hls = _hlsController;
    if (hls == null || !hls.value.hasError || _mediaStopped) return;
    if (_mediaRetryTimer?.isActive ?? false) return;
    hls.removeListener(_onHlsValue);
    _scheduleMediaRetry();
  }

  void _scheduleProbe() {
    _probeTimer?.cancel();
    if (_mediaStopped) return;
    final delaySeconds = [30, 60, 120, 240][_probeAttempts.clamp(0, 3)];
    _probeTimer = Timer(Duration(seconds: delaySeconds), _probeWebrtc);
  }

  void _stopProbe() {
    _probeTimer?.cancel();
    _probeTimer = null;
    _probe?.dispose();
    _probe = null;
  }

  /// Opens a WebRTC connection next to the HLS player; the player keeps
  /// going until this one has an actual picture, so a probe that fails
  /// costs the viewer nothing they can see.
  Future<void> _probeWebrtc() async {
    final gen = _mediaGen;
    if (_mediaStopped || _hlsController == null || _sellerAway) {
      if (!_mediaStopped && _hlsController != null) _scheduleProbe();
      return;
    }
    _probeAttempts++;
    final LiveStreamCredentials credentials;
    try {
      credentials = await _freshCredentials();
    } catch (_) {
      if (!_mediaStopped && gen == _mediaGen) _scheduleProbe();
      return;
    }
    if (_mediaStopped || gen != _mediaGen) return;

    // The track can arrive before watch() returns (it lands with the
    // answer), so the stream is only noted here and adopted below, once
    // the connection object exists to adopt.
    final arrived = Completer<MediaStream>();
    LiveWatchConnection? probe;
    try {
      probe = await LiveWatchConnection.watch(
        credentials,
        onStream: (stream) {
          if (!arrived.isCompleted) arrived.complete(stream);
        },
        // Silent until adopted; after that a drop is handled like any
        // other WebRTC connection's.
        onState: (state) {
          if (probe != null && identical(_watch, probe)) {
            _onWatchState(state, gen, credentials);
          }
        },
      );
    } catch (_) {
      if (!_mediaStopped && gen == _mediaGen) _scheduleProbe();
      return;
    }
    if (_mediaStopped || gen != _mediaGen) {
      await probe.dispose();
      return;
    }
    _probe = probe;
    final stream = await arrived.future
        .then<MediaStream?>((s) => s)
        .timeout(_webrtcPictureGrace, onTimeout: () => null);
    // A restart in the meantime has already disposed of it via _stopProbe.
    if (_mediaStopped || gen != _mediaGen || !identical(_probe, probe)) {
      await probe.dispose();
      return;
    }
    if (stream == null || _hlsController == null) {
      _probe = null;
      await probe.dispose();
      if (_hlsController != null) _scheduleProbe();
      return;
    }
    _adoptProbe(stream);
  }

  /// The probe has a picture: it becomes the connection, and HLS goes.
  void _adoptProbe(MediaStream stream) {
    final hls = _hlsController;
    _probeTimer?.cancel();
    _watch = _probe;
    _probe = null;
    _probeAttempts = 0;
    _mediaAttempts = 0;
    setState(() {
      _remoteRenderer.srcObject = stream;
      _hasWebrtcPicture = true;
      _hlsController = null;
      _triedHls = false;
    });
    hls?.removeListener(_onHlsValue);
    hls?.dispose();
  }

  String _mediaErrorText(Object error) => error is LiveMediaException
      ? error.message
      : 'تعذّر الاتصال بالبث';

  /// يُسقط المقبس الحالي واشتراكه. يُنادى قبل كل محاولة اتصال جديدة وعند
  /// التخلّص، فلا يبقى اشتراكٌ قديم يُطلق onDone بعد أن قام بديله.
  void _closeSocket() {
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
  }

  void _connectWebSocket() {
    try {
      final url = Uri.parse(
        ApiConfig.wsUrl('/ws/live/${widget.sessionId}/?token=$_accessToken'),
      );
      // إلغاء السابق أولاً: مسار onError لا يُغلق القناة، فكان الاشتراك
      // القديم يبقى حيّاً ويُطلق onDone لاحقاً — فتنشأ سلسلة إعادة اتصال
      // ثانية بالتوازي، ومقبسان على نفس الجلسة يعدّان مشاهدَين.
      _closeSocket();

      _channel = WebSocketChannel.connect(url);
      _subscription = _channel!.stream.listen(
        _handleWsMessage,
        onError: (_) => _scheduleReconnect(),
        onDone: _handleWsDone,
      );
      // لا تصفير هنا: `WebSocketChannel.connect` كسولة و`listen` لا تعني
      // أن الاتصال نجح. التصفير في هذا الموضع كان يُبقي التراجع على
      // ثانيتين إلى الأبد — جهاز بلا شبكة يطرق الخادم كل ثانيتين بلا توقّف
      // رغم أن التعليق يقول «حتى 30 ثانية». يُصفَّر عند أول رسالة تصل،
      // وهي الدليل الوحيد على اتصال قائم.
    } catch (_) {
      // Screen still shows the last-known session state — just retry quietly.
      _scheduleReconnect();
    }
  }

  /// A rejected connect() closes with code 4403 (see backend
  /// LiveSessionConsumer.is_banned) before the server ever accepts the
  /// socket — e.g. reopening the stream after already being banned.
  /// Without this check that rejection would just look like a dropped
  /// connection and retry forever.
  void _handleWsDone() {
    if (_channel?.closeCode == 4403) {
      _onBanned();
      return;
    }
    _scheduleReconnect();
  }

  /// A dropped connection is common on mobile networks — without this the
  /// viewer count/comments/now-showing feed just goes silent until the
  /// viewer leaves and reopens the screen. Backs off up to 30s so a
  /// genuinely offline device isn't hammered with reconnect attempts.
  void _scheduleReconnect() {
    if (!mounted || _streamEnded || _banned) return;
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySeconds = [2, 4, 8, 16, 30][
        (_reconnectAttempts - 1).clamp(0, 4)];
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (!mounted || _streamEnded) return;
      // الرمز يُجدَّد قبل العودة: برمز منتهٍ يقبل الخادم القناة كزائر،
      // فيتجاوز المحظور حظره ويختفي اسم المشاهد من قائمة المشاهدين.
      await ApiClient.instance.freshAccessToken();
      if (mounted && !_streamEnded) _connectWebSocket();
    });
  }

  void _handleWsMessage(dynamic raw) {
    // وصلت رسالة، فالاتصال قائم فعلاً — وهنا وحده يُصفَّر
    // التراجع.
    _reconnectAttempts = 0;
    try {
      final data = jsonDecode(raw as String) as Map<String, dynamic>;
      final payload = data['data'] as Map<String, dynamic>? ?? {};

      switch (data['type']) {
        case 'viewer_count':
          if (_session != null) {
            setState(() => _session =
                _session!.copyWith(currentViewerCount: payload['current_viewer_count'] as int? ?? 0));
          }
          break;
        case 'like_update':
          if (_session != null) {
            setState(() => _session = _session!.copyWith(likesCount: payload['likes_count'] as int? ?? 0));
          }
          break;
        case 'product_now_showing':
          setState(() => _nowShowing = LiveSessionItem(
                id: payload['queue_item_id'] as int,
                itemId: payload['item_id'] as int,
                itemTitle: payload['item_title'] as String? ?? '',
                price: double.tryParse(payload['price'].toString()) ?? 0,
                depositAmount: double.tryParse(payload['deposit_amount'].toString()) ?? 0,
                payInFull: payload['pay_in_full'] as bool? ?? false,
                availableQuantity: payload['available_quantity'] as int?,
                order: 0,
                status: 'now_showing',
              ));
          break;
        case 'item_sold_out':
          if (_nowShowing != null && _nowShowing!.id == payload['queue_item_id']) {
            setState(() => _nowShowing = _nowShowing!.copyWith(status: 'sold_out'));
          }
          break;
        case 'auction_started':
          setState(() {
            _nowShowing = null;
            _liveAuction = LiveAuction(
              id: payload['auction_id'] as int,
              itemTitle: payload['item_title'] as String? ?? '',
              startingPrice: double.tryParse(payload['starting_price'].toString()) ?? 0,
              currentPrice: double.tryParse(payload['current_price'].toString()) ?? 0,
              minimumIncrement: double.tryParse(payload['minimum_increment'].toString()) ?? 0,
              minimumNextBid: double.tryParse(payload['minimum_next_bid'].toString()) ?? 0,
              bidDeposit: double.tryParse(payload['bid_deposit'].toString()) ?? 0,
              status: 'active',
              endTime: DateTime.parse(payload['end_time'] as String),
              totalBids: 0,
            );
          });
          _startAuctionTicker();
          break;
        case 'auction_bid':
          if (_liveAuction != null && _liveAuction!.id == payload['auction_id']) {
            setState(() => _liveAuction = _liveAuction!.copyWith(
                  currentPrice: double.tryParse(payload['current_price'].toString()),
                  minimumNextBid: double.tryParse(payload['minimum_next_bid'].toString()),
                  totalBids: payload['total_bids'] as int?,
                ));
            setState(() => _bidPulse++);
          }
          break;
        case 'auction_ended':
          if (_liveAuction != null && _liveAuction!.id == payload['auction_id']) {
            _onAuctionEnded(payload);
          }
          break;
        case 'comment_posted':
          setState(() => _comments.add(LiveComment.fromJson(payload)));
          break;
        case 'comment_deleted':
          setState(() {
            _comments.removeWhere((c) => c.id == payload['comment_id']);
            if (_pinned?.id == payload['comment_id']) _pinned = null;
          });
          break;
        case 'comment_pinned':
          setState(() => _pinned = LiveComment.fromJson(payload));
          break;
        case 'comment_unpinned':
          setState(() => _pinned = null);
          break;
        case 'hearts':
          // قلوبي رُسمت لحظة النقر؛ هذه قلوب الآخرين.
          if (payload['user_id'] != _currentUserId) {
            _heartsKey.currentState?.burst(count: payload['count'] as int? ?? 1);
          }
          break;
        case 'item_reserved':
          _tickerKey.currentState?.add(LiveActivity.purchase(
              '${payload['buyer_username'] ?? 'مشترٍ'} حجز ${payload['item_title'] ?? 'قطعة'}'));
          // ما بقي من القطعة المعروضة بعد حجز غيرك: حدّ الكمية في نافذة
          // الحجز يتبعه، فلا يطلب أحد ما لم يعد موجوداً.
          final left = payload['available_quantity'];
          if (left is int &&
              _nowShowing != null &&
              _nowShowing!.id == payload['queue_item_id']) {
            setState(() => _nowShowing = _nowShowing!.copyWith(availableQuantity: left));
          }
          break;
        case 'viewer_joined':
          if (payload['user_id'] != _currentUserId) {
            _tickerKey.currentState
                ?.add(LiveActivity.joined('${payload['username'] ?? ''} انضم'));
          }
          break;
        case 'stream_ended':
          _onStreamEnded();
          break;
        case 'seller_away':
          setState(() => _sellerAway = true);
          break;
        case 'seller_back':
          setState(() => _sellerAway = false);
          // The seller published again on a new connection. Whatever this
          // screen was attached to belongs to the old one, so take the
          // picture again from the start, WebRTC first.
          _mediaAttempts = 0;
          _restartMedia();
          break;
        case 'viewer_banned':
          if (payload['user_id'] == _currentUserId) _onBanned();
          break;
      }
    } catch (_) {
      // ignore malformed events
    }
  }

  /// Soft-kick for a viewer banned mid-stream (see backend broadcast_live_event
  /// call in the bans view) — the server can't force-close this specific
  /// socket, so the client disconnects itself the moment it sees its own
  /// user_id in the event.
  void _onBanned() {
    if (_banned || _streamEnded) return;
    _banned = true;
    _reconnectTimer?.cancel();
    _closeSocket();
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('تم حظرك'),
        content: const Text('قام صاحب المتجر بحظرك من هذا البث المباشر.'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context);
            },
            child: const Text('حسناً'),
          ),
        ],
      ),
    );
  }

  void _onStreamEnded() {
    if (_streamEnded) return;
    _streamEnded = true;
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('انتهى البث'),
        content: const Text('أنهى صاحب المتجر هذا البث المباشر.'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context);
            },
            child: const Text('حسناً'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadComments() async {
    try {
      final comments =
          await _service.fetchComments(accessToken: _accessToken, sessionId: widget.sessionId);
      if (mounted) setState(() => _comments.addAll(comments));
    } catch (_) {
      // non-critical
    }
  }

  /// انتقل من الشريط العلوي إلى شريط التعليق، في الطرف المقابل لزرّ
  /// الإرسال — زرّ مشاركة واحد في الشاشة لا اثنان.
  void _shareLive() {
    final session = _session;
    if (session == null) return;
    shareLink(
      context,
      text: DeepLinkConfig.liveLink(session.id),
      subject: session.title,
    );
  }

  Future<void> _sendComment(String content) async {
    await _service.postComment(accessToken: _accessToken, sessionId: widget.sessionId, content: content);
  }

  Future<void> _deleteComment(LiveComment comment) async {
    await _service.deleteComment(
        accessToken: _accessToken, sessionId: widget.sessionId, commentId: comment.id);
    setState(() => _comments.removeWhere((c) => c.id == comment.id));
  }

  /// Bans the comment's author from this session only (see backend
  /// LiveSessionBan docstring), then removes the offending comment too —
  /// mirrors LiveBroadcastScreen._banCommentAuthor exactly, only reachable
  /// here when session.isModerator is true.
  Future<void> _banCommentAuthor(LiveComment comment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حظر المستخدم؟'),
        content: Text('لن يستطيع ${isolate(comment.username)} التعليق أو مشاهدة هذا البث بعد الآن.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('تراجع')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حظر', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final result = await _service.banViewer(
      accessToken: _accessToken,
      sessionId: widget.sessionId,
      userId: comment.userId,
    );
    if (!mounted) return;
    if (result.success) {
      await _deleteComment(comment);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
    }
  }

  void _openViewersSheet() {
    showLiveViewersSheet(
      context,
      sessionId: widget.sessionId,
      accessToken: _accessToken,
      currentUserId: _currentUserId,
    );
  }

  // Product-control actions below are only reachable when session.isModerator
  // is true (see _buildModeratorControls) — the backend grants the exact
  // same powers to a session moderator as to the store owner (see
  // LiveSessionViewSet.catalog/show_item/quick_show/quick_auction, all
  // gated by _can_moderate_live_session), so these mirror
  // LiveBroadcastScreen's versions exactly via the shared sheets/dialogs.

  Future<void> _openCatalogSheet() async {
    await showLiveCatalogSheet(
      context,
      sessionId: widget.sessionId,
      accessToken: _accessToken,
      service: _service,
      onShown: (item) => setState(() => _nowShowing = item),
    );
  }

  Future<void> _openQuickShowDialog() async {
    final result = await showLiveQuickShowDialog(context);
    if (result == null) return;

    final response = await _service.quickShow(
      accessToken: _accessToken,
      sessionId: widget.sessionId,
      title: result.title,
      price: result.price,
      depositAmount: result.deposit,
      quantity: result.quantity,
    );
    if (!mounted) return;
    if (response.success) {
      final session = await _service.fetchLiveSessionDetail(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
      );
      setState(() => _nowShowing = session.currentNowShowing);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(response.message)));
    }
  }

  Future<void> _openQuickAuctionDialog() async {
    final result = await showLiveQuickAuctionDialog(context);
    if (result == null) return;

    final response = await _service.quickAuction(
      accessToken: _accessToken,
      sessionId: widget.sessionId,
      title: result.title,
      startingPrice: result.startingPrice,
      minimumIncrement: result.minimumIncrement,
      bidDeposit: result.bidDeposit,
      quantity: result.quantity,
    );
    if (!mounted) return;
    if (response.success && response.auction != null) {
      setState(() {
        _nowShowing = null;
        _liveAuction = response.auction;
      });
      _startAuctionTicker();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(response.message)));
    }
  }

  Future<void> _toggleLike() async {
    if (_session == null) return;
    final wasLiked = _session!.isLikedByMe;
    // optimistic update
    setState(() => _session = _session!.copyWith(
          isLikedByMe: !wasLiked,
          likesCount: _session!.likesCount + (wasLiked ? -1 : 1),
        ));
    final result = wasLiked
        ? await _service.unlikeSession(accessToken: _accessToken, sessionId: widget.sessionId)
        : await _service.likeSession(accessToken: _accessToken, sessionId: widget.sessionId);
    if (mounted && _session != null) {
      setState(() => _session = _session!.copyWith(likesCount: result.likesCount));
      context.read<LiveSessionsProvider>().applyLikeUpdate(widget.sessionId, !wasLiked, result.likesCount);
    }
  }

  Future<Uint8List?> _captureFrame() async {
    try {
      final boundary =
          _videoBoundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 1.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      return byteData.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  Future<void> _openReserveSheet() async {
    final nowShowing = _nowShowing;
    if (nowShowing == null || !nowShowing.isNowShowing) return;

    if (!_videoReady) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('لا يوجد بث فيديو نشط حالياً — لا يمكن الحجز بدون لقطة من البث'),
      ));
      return;
    }

    setState(() => _isCapturing = true);
    final screenshotBytes = await _captureFrame();
    if (!mounted) return;
    setState(() => _isCapturing = false);

    if (screenshotBytes == null || screenshotBytes.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('تعذّر التقاط لقطة من البث، حاول مجدداً')));
      return;
    }

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _ReserveSheet(
        sessionId: widget.sessionId,
        queueItem: nowShowing,
        screenshotBytes: screenshotBytes,
        accessToken: _accessToken,
        service: _service,
      ),
    );

    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(nowShowing.payInFull
            ? '✅ تم الحجز وخصم الثمن من محفظتك'
            : '✅ تم الحجز وخصم العربون من محفظتك'),
        backgroundColor: AppColors.success,
      ));
      _startReserveCooldown();
    }
  }

  /// A short pause between successive reserve taps — each tap reserves
  /// exactly one piece, so this keeps one eager viewer from instantly
  /// buying up all the stock in a rapid-fire tapping burst.
  void _startReserveCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _reserveCooldownSeconds = 5);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _reserveCooldownSeconds--;
        if (_reserveCooldownSeconds <= 0) {
          _reserveCooldownSeconds = 0;
          timer.cancel();
        }
      });
    });
  }

  void _startAuctionTicker() {
    _auctionTicker?.cancel();
    _auctionTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _onAuctionEnded(Map<String, dynamic> payload) {
    _auctionTicker?.cancel();
    final winner = payload['winner_username'] as String?;
    final iWon = winner != null && winner == _currentUsername;
    setState(() => _liveAuction = null);
    if (!mounted) return;

    if (iWon) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('🎉 مبروك، فزت بالمزاد!'),
          content: const Text('أكمل حجزك الآن من صفحة حجوزاتي خلال 48 ساعة.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('لاحقاً')),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ReservationsScreen()),
                );
              },
              child: const Text('اذهب إلى حجوزاتي'),
            ),
          ],
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(winner != null ? '🔨 انتهى المزاد — الفائز: $winner' : '🔨 انتهى المزاد بدون فائز'),
        backgroundColor: AppColors.secondary,
      ));
    }
  }

  Future<void> _placeBid(double amount) async {
    final auction = _liveAuction;
    if (auction == null) return;
    setState(() => _isBidding = true);
    final result = await AuctionService().placeBid(
      accessToken: _accessToken,
      auctionId: auction.id,
      amount: amount,
    );
    if (!mounted) return;
    setState(() => _isBidding = false);
    if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
    } else {
      // أول مزايدة ناجحة هي أول لحظة يصبح فيها الإشعار مفيدًا فعليًا —
      // نطلب إذن الإشعارات هنا بدل أول فتحة للتطبيق.
      NotificationService.requestPermissionIfNeeded();
    }
  }

  void _tapHeart() {
    if (_session?.isLive != true || _banned) return;
    _heartsKey.currentState?.burst(mine: true);
    _pendingHearts++;
    _heartsFlushTimer ??= Timer(const Duration(seconds: 2), () {
      _heartsFlushTimer = null;
      _flushHearts();
    });
  }

  void _flushHearts() {
    if (_pendingHearts == 0) return;
    final count = _pendingHearts;
    _pendingHearts = 0;
    _service.sendHearts(sessionId: widget.sessionId, count: count);
  }

  Future<void> _pinComment(LiveComment comment) async {
    final ok = await _service.pinComment(sessionId: widget.sessionId, commentId: comment.id);
    if (ok && mounted) setState(() => _pinned = comment);
  }

  Future<void> _unpinComment() async {
    final ok = await _service.unpinComment(sessionId: widget.sessionId);
    if (ok && mounted) setState(() => _pinned = null);
  }

  @override
  void dispose() {
    // يُعاد السكون فور الخروج، وإلا بقيت الشاشة مضاءة في بقية التطبيق.
    WakelockPlus.disable();
    _cooldownTimer?.cancel();
    _auctionTicker?.cancel();
    _heartsFlushTimer?.cancel();
    _flushHearts();
    _reconnectTimer?.cancel();
    _closeSocket();
    _pictureTimeout?.cancel();
    _mediaRetryTimer?.cancel();
    _mediaStallTimer?.cancel();
    _stopProbe();
    _watch?.dispose();
    _remoteRenderer.dispose();
    _hlsController?.removeListener(_onHlsValue);
    _hlsController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loadError != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text(_loadError!, style: const TextStyle(color: Colors.white)),
        ),
      );
    }
    if (_session == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    final session = _session!;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                // نقرتان على الصورة = قلب، كما في تيك توك.
                onDoubleTap: _tapHeart,
                child: RepaintBoundary(
                  key: _videoBoundaryKey,
                  child: _buildRemoteVideo(),
                ),
              ),
            ),
            if (_sellerAway)
              // فوق الصورة المتجمّدة: المشاهد يعرف لماذا توقّفت، ولا يظنّها
              // عطلاً في هاتفه.
              Positioned.fill(
                child: IgnorePointer(
                  child: Container(
                    color: Colors.black54,
                    alignment: Alignment.center,
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wifi_off_rounded, color: Colors.white, size: 40),
                        SizedBox(height: 12),
                        Text('انقطع بث التاجر — ننتظر عودته',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              bottom: 120,
              width: 120,
              height: 320,
              child: FloatingHearts(key: _heartsKey),
            ),
            SafeArea(
              child: Column(
                children: [
                  _buildTopBar(session),
                  if (_liveAuction != null)
                    _buildAuctionCard()
                  else if (_nowShowing != null)
                    _buildNowShowingCard(),
                  const Spacer(),
                  LiveActivityTicker(key: _tickerKey),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: LiveCommentsPanel(
                          comments: _comments,
                          currentUserId: _currentUserId,
                          isModerator: session.isModerator,
                          onSend: _sendComment,
                          onShare: _session == null ? null : _shareLive,
                          onDelete: _deleteComment,
                          onBan: _banCommentAuthor,
                          pinned: _pinned,
                          onPin: _pinComment,
                          onUnpin: _unpinComment,
                          quickReplies: _quickReplies,
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 58, left: 6),
                        child: _buildHeartButton(),
                      ),
                    ],
                  ),
                  if (session.isModerator) _buildModeratorControls(),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRemoteVideo() {
    if (_mediaError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_mediaError!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
        ),
      );
    }

    final hls = _hlsController;
    if (hls != null && hls.value.isInitialized) {
      // Same fitting as the reels pager, for the same reason: `cover`
      // alone eats a third of a square or landscape frame, `contain`
      // alone letterboxes a portrait one that would have filled the
      // screen. Clipping is what keeps `cover`'s overflow off the
      // overlaid comments and buttons.
      return LayoutBuilder(
        builder: (context, constraints) => SizedBox.expand(
          child: FittedBox(
            fit: _fitForVideo(hls.value.aspectRatio, constraints.biggest),
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: hls.value.size.width,
              height: hls.value.size.height,
              child: VideoPlayer(hls),
            ),
          ),
        ),
      );
    }

    if (_hasWebrtcPicture) {
      return RTCVideoView(
        _remoteRenderer,
        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
      );
    }

    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: Colors.white),
          SizedBox(height: 12),
          Text('بانتظار بدء البث...', style: TextStyle(color: Colors.white70)),
        ],
      ),
    );
  }

  BoxFit _fitForVideo(double videoAspect, Size box) {
    if (box.width <= 0 || box.height <= 0 || videoAspect <= 0) {
      return BoxFit.contain;
    }
    final boxAspect = box.width / box.height;
    final crop =
        videoAspect > boxAspect ? videoAspect / boxAspect : boxAspect / videoAspect;
    return crop <= _maxCoverCropFactor ? BoxFit.cover : BoxFit.contain;
  }

  Widget _buildTopBar(LiveSession session) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white),
            onPressed: () => Navigator.pop(context),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(session.title,
                    textDirection: titleDirectionOf(session.title),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                Text(session.store.name,
                    textDirection: titleDirectionOf(session.store.name),
                    style: const TextStyle(color: Colors.white70, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          session.isModerator
              ? GestureDetector(
                  onTap: _openViewersSheet,
                  child: _StatChip(icon: Icons.visibility, label: '${session.currentViewerCount}'),
                )
              : _StatChip(icon: Icons.visibility, label: '${session.currentViewerCount}'),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: _toggleLike,
            child: _StatChip(
              icon: session.isLikedByMe ? Icons.favorite : Icons.favorite_border,
              label: '${session.likesCount}',
              iconColor: session.isLikedByMe ? AppColors.error : Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNowShowingCard() {
    final item = _nowShowing!;
    final videoReady = _videoReady;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(item.itemTitle,
                    textDirection: titleDirectionOf(item.itemTitle),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(
                  item.payInFull
                      ? formatIqd(item.price)
                      : '${formatIqd(item.price)} — عربون ${formatIqd(item.depositAmount)}',
                  style: const TextStyle(color: AppColors.gold, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          item.isSoldOut
              ? const Chip(label: Text('نفدت الكمية'), backgroundColor: AppColors.error)
              : ElevatedButton.icon(
                  onPressed: (_isCapturing || !videoReady || _sellerAway ||
                          _reserveCooldownSeconds > 0)
                      ? null
                      : _openReserveSheet,
                  icon: _isCapturing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.bookmark_add),
                  label: Text(_sellerAway
                      ? 'انقطع بث التاجر'
                      : _reserveCooldownSeconds > 0
                          ? 'انتظر $_reserveCooldownSecondsث'
                          : (videoReady ? 'احجز الآن' : 'بانتظار البث')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: (videoReady && _reserveCooldownSeconds == 0)
                        ? AppColors.error
                        : AppColors.onSurfaceVariant,
                  ),
                ),
        ],
      ),
    );
  }
  Widget _buildHeartButton() {
    return Material(
      color: Colors.black.withValues(alpha: 0.35),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _tapHeart,
        child: const Padding(
          padding: EdgeInsets.all(10),
          child: Icon(Icons.favorite, color: Color(0xFFFF3B6B), size: 28),
        ),
      ),
    );
  }

  Widget _buildAuctionCard() {
    final auction = _liveAuction!;
    final remaining = auction.timeRemaining;
    final minutes = remaining.inMinutes.toString().padLeft(2, '0');
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.gold, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.gavel, color: AppColors.gold, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(auction.itemTitle,
                    textDirection: titleDirectionOf(auction.itemTitle),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
              Text('$minutes:$seconds',
                  style: const TextStyle(
                      color: AppColors.gold, fontWeight: FontWeight.bold, fontSize: 16)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              TweenAnimationBuilder<double>(
                key: ValueKey(_bidPulse),
                tween: Tween(begin: _bidPulse == 0 ? 1.0 : 1.35, end: 1.0),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutBack,
                builder: (context, scale, child) => Transform.scale(
                  scale: scale,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(formatIqd(auction.currentPrice),
                      style: TextStyle(
                          color: scale > 1.05 ? AppColors.gold : Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 20)),
                ),
              ),
              const Spacer(),
              Text('${auction.totalBids} مزايدة',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
          Text('عربون المشاركة: ${formatIqd(auction.bidDeposit)}',
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            onPressed: (!_isBidding && remaining > Duration.zero)
                ? () => _placeBid(auction.minimumNextBid)
                : null,
            icon: _isBidding
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black87))
                : const Icon(Icons.gavel),
            label: Text('زايد الآن بـ ${formatIqd(auction.minimumNextBid)}'),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  /// Only rendered when session.isModerator is true — same three "show a
  /// product" actions as LiveBroadcastScreen's bottom controls, granted to
  /// this viewer because the store owner made them a session moderator.
  Widget _buildModeratorControls() {
    final auctionActive = _liveAuction != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: auctionActive ? null : _openCatalogSheet,
                  icon: const Icon(Icons.storefront),
                  label: const Text('اعرض من المنتجات'),
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryContainer),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: auctionActive ? null : _openQuickShowDialog,
                  icon: const Icon(Icons.flash_on),
                  label: const Text('عرض سريع'),
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.secondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: auctionActive ? null : _openQuickAuctionDialog,
              icon: const Icon(Icons.gavel),
              label: const Text('مزاد سريع (دقيقتان)'),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.gold, foregroundColor: Colors.black87),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color iconColor;
  const _StatChip({required this.icon, required this.label, this.iconColor = Colors.white});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: iconColor),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
      ]),
    );
  }
}

/// Confirms quantity, shows the captured screenshot as proof, and submits
/// the reservation (deposit charged immediately from the buyer's wallet).
class _ReserveSheet extends StatefulWidget {
  final int sessionId;
  final LiveSessionItem queueItem;
  final Uint8List screenshotBytes;
  final String accessToken;
  final LiveSessionService service;

  const _ReserveSheet({
    required this.sessionId,
    required this.queueItem,
    required this.screenshotBytes,
    required this.accessToken,
    required this.service,
  });

  @override
  State<_ReserveSheet> createState() => _ReserveSheetState();
}

class _ReserveSheetState extends State<_ReserveSheet> {
  int _quantity = 1;
  bool _isSubmitting = false;
  bool _resolvingLocation = true;
  LocationPickerResult? _delivery;

  /// لماذا رُفض الحجز، داخل النافذة نفسها: الشريط السفلي (SnackBar) يُرسم
  /// على الشاشة التي خلفها، فكان المشتري يضغط ولا يرى شيئاً.
  String? _error;

  /// إرشاد لا خطأ — بعد العودة من شحن المحفظة.
  String? _hint;

  /// ما بقي من القطعة: من البث، ثم من جواب الخادم إن طُلب أكثر منه.
  /// null من خادم قديم: لا حدّ هنا، والخادم يحكم عند الحجز.
  int? _stock;

  bool get _soldOut => _stock != null && _stock! < 1;

  @override
  void initState() {
    super.initState();
    _stock = widget.queueItem.availableQuantity;
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolveDeliveryLocation());
  }

  void _increase() {
    final cap = _stock;
    if (cap != null && _quantity >= cap) {
      setState(() {
        _hint = null;
        _error = cap < 1 ? 'نفدت الكمية' : 'المتوفّر $cap فقط — لا يمكن حجز أكثر';
      });
      return;
    }
    setState(() {
      _quantity++;
      _error = null;
    });
  }

  /// Silently reuses the buyer's saved address (same one-tap-reserve
  /// experience as before delivery addresses were required) — only
  /// interrupts the flow when there is truly no address to fall back to,
  /// and even then skips straight to "add" instead of an empty picker list.
  Future<void> _resolveDeliveryLocation() async {
    final provider = context.read<LocationProvider>();
    await provider.loadMyLocations(widget.accessToken);
    if (!mounted) return;

    if (provider.myLocations.isNotEmpty) {
      setState(() {
        _delivery = LocationPickerResult.fromLocation(provider.myLocations.first);
        _resolvingLocation = false;
      });
      return;
    }

    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AddEditLocationScreen()),
    );
    if (!mounted) return;
    setState(() {
      if (added == true && provider.myLocations.isNotEmpty) {
        _delivery = LocationPickerResult.fromLocation(provider.myLocations.first);
      }
      _resolvingLocation = false;
    });
  }

  Future<void> _changeLocation() async {
    final loc = await showLocationPickerSheet(
      context,
      token: widget.accessToken,
      title: 'اختر موقع التسليم',
    );
    if (!mounted || loc == null) return;
    setState(() => _delivery = LocationPickerResult.fromLocation(loc));
  }

  Future<void> _submit() async {
    if (_delivery == null) return;

    setState(() {
      _isSubmitting = true;
      _error = null;
      _hint = null;
    });
    final result = await widget.service.reserveItem(
      accessToken: widget.accessToken,
      sessionId: widget.sessionId,
      queueItemId: widget.queueItem.id,
      quantity: _quantity,
      screenshotBytes: widget.screenshotBytes,
      deliveryLocationId: _delivery!.locationId,
      payInFull: widget.queueItem.payInFull,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (result.success) {
      Navigator.pop(context, true);
      return;
    }
    if (result.isShortOfMoney) {
      await _offerTopUp(result);
      return;
    }
    if (result.isShortOfStock) {
      // حجز غيره قبله: ننزل بالكمية إلى ما بقي، ويضغط مرة أخرى عارفاً.
      final left = result.availableQuantity ?? 0;
      setState(() {
        _stock = left;
        if (left > 0 && _quantity > left) _quantity = left;
        _error = left > 0
            ? 'المتوفّر الآن $left فقط — عدّلنا الكمية، اضغط «احجز» مرة أخرى'
            : 'نفدت الكمية — حجزها غيرك قبلك';
      });
      return;
    }
    setState(() => _error = result.message);
  }

  /// الرصيد لا يكفي: يُعرض الطريق لا العائق. «إنهاء» يغلق الحجز كله،
  /// و«شحن المحفظة» يفتح المحفظة ثم يعيد المشتري إلى هذه النافذة كما
  /// تركها — اللقطة والكمية والعنوان — ليضغط «احجز» مرة أخرى.
  Future<void> _offerTopUp(LiveReserveResult r) async {
    final topUp = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.account_balance_wallet_outlined,
          color: AppColors.error,
          size: 40,
        ),
        title: const Text('رصيد محفظتك لا يكفي'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (r.required != null)
              _MoneyRow(
                label: widget.queueItem.payInFull
                    ? 'الثمن المستحق الآن'
                    : 'العربون المستحق الآن',
                amount: r.required!,
              ),
            if (r.available != null)
              _MoneyRow(label: 'رصيد محفظتك', amount: r.available!),
            if (r.missing != null)
              _MoneyRow(label: 'ينقصك', amount: r.missing!, strong: true),
            if (r.required == null) Text(r.message),
            const SizedBox(height: 12),
            const Text(
              'اشحن محفظتك ثم عُد إلى هنا لتكمل الحجز، أو أنهِ الحجز الآن.',
              style: TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إنهاء'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.add_card_outlined, size: 18),
            label: const Text('شحن المحفظة'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    // أُغلقت النافذة بلمسة خارجها: لا قرار — يبقى في الحجز.
    if (topUp == null) return;
    if (!topUp) {
      Navigator.pop(context, false);
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const WalletScreen()),
    );
    if (!mounted) return;
    setState(() {
      _error = null;
      _hint = 'شحنت محفظتك؟ اضغط «احجز» لتكمل الحجز';
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.queueItem;
    final payNow = (item.payInFull ? item.price : item.depositAmount) * _quantity;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('تأكيد الحجز', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.memory(
              widget.screenshotBytes,
              height: 140,
              width: double.infinity,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(height: 12),
          Text(item.itemTitle, textDirection: titleDirectionOf(item.itemTitle), style: const TextStyle(fontWeight: FontWeight.bold)),
          Text('${formatIqd(item.price)} للقطعة الواحدة'),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
              ),
              Text('$_quantity', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              IconButton(
                icon: const Icon(Icons.add_circle_outline),
                onPressed: _soldOut ? null : _increase,
              ),
            ],
          ),
          if (_stock != null)
            Text(
              _soldOut ? 'نفدت الكمية' : 'المتوفّر: $_stock',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: _soldOut || _quantity >= _stock!
                    ? AppColors.error
                    : AppColors.onSurfaceVariant,
              ),
            ),
          Text(
              item.payInFull
                  ? 'المبلغ المستحق الآن: ${formatIqd(payNow)}'
                  : 'العربون المستحق الآن: ${formatIqd(payNow)}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.primary)),
          const SizedBox(height: 4),
          Text(
              item.payInFull
                  ? 'يُدفع الثمن كاملاً من محفظتك، ويسلّمك البائع الطلب'
                  : 'يُدفع باقي الثمن وأجرة التوصيل نقداً عند الاستلام',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant)),
          const SizedBox(height: 12),
          if (_resolvingLocation)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Center(
                  child: SizedBox(
                      height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else if (_delivery != null)
            Row(
              children: [
                const Icon(Icons.location_on_outlined, size: 16, color: AppColors.onSurfaceVariant),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'التسليم إلى: ${_delivery!.address}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: AppColors.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: _changeLocation,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: Size.zero),
                  child: const Text('تغيير', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          if (_error != null || _hint != null) ...[
            const SizedBox(height: 12),
            _SheetNotice(text: _error ?? _hint!, isError: _error != null),
          ],
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: (_isSubmitting || _resolvingLocation || _delivery == null || _soldOut)
                ? null
                : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: _isSubmitting
                ? const SizedBox(
                    height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(item.payInFull ? 'احجز وادفع الثمن' : 'احجز وادفع العربون'),
          ),
        ],
      ),
    );
  }
}

/// سطر مبلغ في نافذة «الرصيد لا يكفي».
class _MoneyRow extends StatelessWidget {
  final String label;
  final double amount;
  final bool strong;

  const _MoneyRow({required this.label, required this.amount, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: strong ? 15 : 14,
      fontWeight: strong ? FontWeight.bold : FontWeight.normal,
      color: strong ? AppColors.error : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(formatIqd(amount), style: style),
        ],
      ),
    );
  }
}

/// خطأ أو إرشاد داخل نافذة الحجز.
class _SheetNotice extends StatelessWidget {
  final String text;
  final bool isError;

  const _SheetNotice({required this.text, required this.isError});

  @override
  Widget build(BuildContext context) {
    final color = isError ? AppColors.error : AppColors.primary;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(isError ? Icons.error_outline : Icons.info_outline, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 13))),
        ],
      ),
    );
  }
}
