import 'live_summary_screen.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../config/api_config.dart';
import '../../config/deep_link_config.dart';
import '../../models/live_comment.dart';
import '../../models/live_session.dart';
import '../../providers/auth_provider.dart';
import '../../services/api_client.dart';
import '../../services/auction_service.dart';
import '../../services/live_media_client.dart';
import '../../services/live_session_service.dart';
import '../../utils/share_helper.dart';
import '../../theme/app_colors.dart';
import '../../utils/formatters.dart';
import '../../widgets/live/floating_hearts.dart';
import '../../widgets/live/live_activity_ticker.dart';
import '../../widgets/live/live_comments_panel.dart';
import '../../widgets/live/live_product_control_sheets.dart';
import '../../widgets/live/live_viewers_sheet.dart';
import '../../utils/error_text.dart';
import '../../utils/bidi.dart';
import '../../widgets/system_nav_inset.dart';

/// Store owner's live-broadcast control screen: publishes the camera feed
/// to our media server over WHIP (see LiveBroadcastConnection), and
/// controls the session (catalog picker / quick-show / end) over REST
/// while a WebSocket relays viewer count, comments, and reservation events
/// in real time. Same WS pattern as StoreChatScreen (?token= query param,
/// raw WebSocketChannel owned by this State).
class LiveBroadcastScreen extends StatefulWidget {
  final int sessionId;
  const LiveBroadcastScreen({super.key, required this.sessionId});

  @override
  State<LiveBroadcastScreen> createState() => _LiveBroadcastScreenState();
}

class _LiveBroadcastScreenState extends State<LiveBroadcastScreen> with NavStrip {
  final _service = LiveSessionService();

  LiveSession? _session;
  LiveSessionItem? _nowShowing;
  String? _loadError;

  LiveBroadcastConnection? _broadcast;
  final _localRenderer = RTCVideoRenderer();
  String? _mediaError;

  /// The picture stopped reaching the server and the screen is publishing
  /// again on its own. The camera preview stays on; a banner says so.
  bool _mediaDown = false;
  bool _mediaReconnecting = false;
  int _mediaAttempts = 0;
  Timer? _mediaRetryTimer;

  /// `disconnected` is often a blip ICE recovers from by itself (a lift, a
  /// handover between towers), so it gets this long before it counts.
  Timer? _mediaStallTimer;

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;

  final List<LiveComment> _comments = [];
  LiveComment? _pinned;
  // التاجر يرى قلوب جمهوره ومن حجز ومن انضم، كما يراها المشاهدون.
  final _heartsKey = GlobalKey<FloatingHeartsState>();
  final _tickerKey = GlobalKey<LiveActivityTickerState>();
  bool _isEnding = false;

  LiveAuction? _liveAuction;
  Timer? _auctionTicker;
  bool _isEndingAuction = false;

  String get _accessToken => context.read<AuthProvider>().accessToken!;
  int? get _currentUserId => context.read<AuthProvider>().user?.id;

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
    try {
      final session = await _service.fetchLiveSessionDetail(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
      );
      if (!mounted) return;
      setState(() {
        _session = session;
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

  Future<void> _initMedia() async {
    final statuses = await [Permission.camera, Permission.microphone].request();
    final granted = (statuses[Permission.camera]?.isGranted ?? false) &&
        (statuses[Permission.microphone]?.isGranted ?? false);
    if (!granted) {
      if (mounted) setState(() => _mediaError = 'يجب السماح بالوصول إلى الكاميرا والميكروفون لبدء البث');
      return;
    }

    try {
      final credentials = await _service.fetchStreamCredentials(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
        role: 'publisher',
      );
      await _localRenderer.initialize();
      final broadcast = await LiveBroadcastConnection.publish(
        credentials,
        onState: _onMediaState,
      );
      if (!mounted) {
        // The owner left while the offer was in flight: let go of the
        // camera rather than hold the lens open behind a closed screen.
        await broadcast.dispose();
        return;
      }
      setState(() {
        _broadcast = broadcast;
        _localRenderer.srcObject = broadcast.localStream;
      });
    } catch (e) {
      if (mounted) setState(() => _mediaError = _mediaErrorText(e));
    }
  }

  /// Losing the connection used to end the broadcast in all but name: the
  /// seller was told to end and start again, and every viewer left with it.
  /// Now the screen publishes again by itself, with fresh credentials each
  /// time. The server keeps the session live for
  /// LIVE_PUBLISHER_GRACE_MINUTES meanwhile, and viewers get `seller_back`
  /// the moment the new publish lands.
  void _onMediaState(LiveMediaState state) {
    if (!mounted || _isEnding) return;
    switch (state) {
      case LiveMediaState.live:
        _mediaStallTimer?.cancel();
        _mediaRetryTimer?.cancel();
        _mediaAttempts = 0;
        if (_mediaDown) setState(() => _mediaDown = false);
        break;
      case LiveMediaState.reconnecting:
        _mediaStallTimer?.cancel();
        _mediaStallTimer = Timer(_mediaStallGrace, _reconnectMedia);
        break;
      case LiveMediaState.failed:
        _mediaStallTimer?.cancel();
        _reconnectMedia();
        break;
      case LiveMediaState.connecting:
        break;
    }
  }

  static const _mediaStallGrace = Duration(seconds: 5);

  /// One attempt, then a retry backing off to 30s while it keeps failing.
  /// No cap: the server ends an abandoned session on its own, and each
  /// attempt first asks whether that has happened.
  Future<void> _reconnectMedia() async {
    if (!mounted || _isEnding || _mediaReconnecting) return;
    final broadcast = _broadcast;
    if (broadcast == null) return;
    _mediaRetryTimer?.cancel();
    _mediaReconnecting = true;
    if (!_mediaDown) setState(() => _mediaDown = true);
    try {
      // Before republishing: past the grace period the server has ended
      // the session, and the publish hook would refuse it anyway.
      final session = await _service.fetchLiveSessionDetail(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
      );
      if (!mounted || _isEnding) return;
      if (session.status != 'live' && session.status != 'scheduled') {
        _onSessionEndedElsewhere();
        return;
      }
      await ApiClient.instance.freshAccessToken();
      if (!mounted) return;
      final credentials = await _service.fetchStreamCredentials(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
        role: 'publisher',
      );
      if (!mounted || _isEnding) return;
      final fresh = await broadcast.reconnect(credentials, onState: _onMediaState);
      if (!mounted) {
        await fresh.dispose();
        return;
      }
      setState(() {
        _broadcast = fresh;
        _localRenderer.srcObject = fresh.localStream;
      });
      // `_mediaDown` clears when the new connection reports `live`.
    } catch (_) {
      if (!mounted || _isEnding) return;
      _mediaAttempts++;
      final delaySeconds =
          [2, 4, 8, 16, 30][(_mediaAttempts - 1).clamp(0, 4)];
      _mediaRetryTimer =
          Timer(Duration(seconds: delaySeconds), _reconnectMedia);
    } finally {
      _mediaReconnecting = false;
    }
  }

  /// The server ended the broadcast while the seller was cut off: the same
  /// place the end button leads.
  void _onSessionEndedElsewhere() {
    _mediaRetryTimer?.cancel();
    _mediaStallTimer?.cancel();
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) => LiveSummaryScreen(sessionId: widget.sessionId)),
    );
  }

  String _mediaErrorText(Object error) => error is LiveMediaException
      ? error.message
      : 'تعذّر بدء البث';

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
        onDone: _scheduleReconnect,
      );
      // لا تصفير هنا: `WebSocketChannel.connect` كسولة و`listen` لا تعني
      // أن الاتصال نجح. التصفير في هذا الموضع كان يُبقي التراجع على
      // ثانيتين إلى الأبد — جهاز بلا شبكة يطرق الخادم كل ثانيتين بلا توقّف
      // رغم أن التعليق يقول «حتى 30 ثانية». يُصفَّر عند أول رسالة تصل،
      // وهي الدليل الوحيد على اتصال قائم.
    } catch (_) {
      // REST controls still work without the live feed — just retry quietly.
      _scheduleReconnect();
    }
  }

  /// A dropped connection is common on mobile networks — without this the
  /// viewer count/comments feed just goes silent until the owner leaves and
  /// reopens the screen. Backs off up to 30s so a genuinely offline device
  /// isn't hammered with reconnect attempts.
  void _scheduleReconnect() {
    if (!mounted) return;
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySeconds = [2, 4, 8, 16, 30][
        (_reconnectAttempts - 1).clamp(0, 4)];
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () async {
      if (!mounted) return;
      // الرمز يُجدَّد قبل العودة: برمز منتهٍ يقبل الخادم القناة كزائر،
      // فيتجاوز المحظور حظره ويختفي اسم المشاهد من قائمة المشاهدين.
      await ApiClient.instance.freshAccessToken();
      if (mounted) _connectWebSocket();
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
            setState(() => _session = _session!.copyWith(
                  currentViewerCount: payload['current_viewer_count'] as int? ?? 0,
                ));
          }
          break;
        case 'like_update':
          if (_session != null) {
            setState(() => _session = _session!.copyWith(likesCount: payload['likes_count'] as int? ?? 0));
          }
          break;
        case 'item_reserved':
          _tickerKey.currentState?.add(LiveActivity.purchase(
              '${payload['buyer_username'] ?? 'مشترٍ'} حجز ${payload['item_title'] ?? 'المنتج المعروض'}'));
          break;
        case 'viewer_joined':
          _tickerKey.currentState
              ?.add(LiveActivity.joined('${payload['username'] ?? ''} انضم'));
          break;
        case 'hearts':
          _heartsKey.currentState?.burst(count: payload['count'] as int? ?? 1);
          break;
        case 'comment_pinned':
          setState(() => _pinned = LiveComment.fromJson(payload));
          break;
        case 'comment_unpinned':
          setState(() => _pinned = null);
          break;
        case 'item_sold_out':
          setState(() => _nowShowing = _nowShowing?.copyWith(status: 'sold_out'));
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
        case 'auction_started':
          // The backend demotes any now-showing fixed item the moment an
          // auction starts — reflect that locally too so both never show at once.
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
          }
          break;
        case 'auction_ended':
          if (_liveAuction != null && _liveAuction!.id == payload['auction_id']) {
            _auctionTicker?.cancel();
            final winner = payload['winner_username'] as String?;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(winner != null ? '🔨 انتهى المزاد — الفائز: $winner' : '🔨 انتهى المزاد بدون فائز'),
              backgroundColor: AppColors.secondary,
            ));
            setState(() => _liveAuction = null);
          }
          break;
      }
    } catch (_) {
      // ignore malformed events
    }
  }

  void _startAuctionTicker() {
    _auctionTicker?.cancel();
    _auctionTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _loadComments() async {
    try {
      final comments = await _service.fetchComments(
        accessToken: _accessToken,
        sessionId: widget.sessionId,
      );
      if (mounted) setState(() => _comments.addAll(comments));
    } catch (_) {
      // non-critical
    }
  }

  Future<void> _sendComment(String content) async {
    await _service.postComment(accessToken: _accessToken, sessionId: widget.sessionId, content: content);
  }

  Future<void> _deleteComment(LiveComment comment) async {
    await _service.deleteComment(
      accessToken: _accessToken,
      sessionId: widget.sessionId,
      commentId: comment.id,
    );
    setState(() => _comments.removeWhere((c) => c.id == comment.id));
  }

  /// Bans the comment's author from this session only (see backend
  /// LiveSessionBan docstring), then removes the offending comment too.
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

  Future<void> _endAuctionNow() async {
    final auction = _liveAuction;
    if (auction == null) return;
    setState(() => _isEndingAuction = true);
    final result = await AuctionService().endAuctionEarly(
      accessToken: _accessToken,
      auctionId: auction.id,
    );
    if (!mounted) return;
    setState(() => _isEndingAuction = false);
    if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
    }
    // On success, the auction_ended WS event (broadcast by the backend)
    // clears _liveAuction and shows the result — nothing more to do here.
  }

  /// البائع يبدأ على الكاميرا الخلفية (نطلبها صراحةً عند فتح الكاميرا) لأنها
  /// التي تصوّر البضاعة — لكنه يحتاج الأمامية ليخاطب المشاهدين بوجهه،
  /// ثم يعود. وبلا مبدّل كان عليه إنهاء البث وبدء غيره.
  bool _usingFrontCamera = false;
  bool _switchingCamera = false;

  Future<void> _switchCamera() async {
    final broadcast = _broadcast;
    // أثناء التبديل تُغلق الكاميرا وتُفتح الأخرى؛ ضغطتان متتابعتان
    // تتداخلان على جهاز بطيء وقد تُجمّد المعاينة.
    if (broadcast == null || _switchingCamera) return;

    setState(() => _switchingCamera = true);
    try {
      await broadcast.switchCamera();
      if (mounted) setState(() => _usingFrontCamera = !_usingFrontCamera);
    } catch (e) {
      if (!mounted) return;
      // لا يُنهى البث لأجل كاميرا: الفشل هنا يعني أن الجهاز لا يملك
      // عدستين أو أن إحداهما مشغولة — والبث قائم على الأخرى كما هو.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذّر تبديل الكاميرا')),
      );
    } finally {
      if (mounted) setState(() => _switchingCamera = false);
    }
  }

  /// يدعو البائع الناس إلى بثّه وهو يبثّ.
  ///
  /// لم يكن للبائع طريق إلى هذا أصلاً — زرّ المشاركة كان في شاشة المشاهد
  /// وحدها، أي أن من يملك سبباً للدعوة هو الوحيد الذي لا يستطيعها.
  void _shareLive() {
    final session = _session;
    if (session == null) return;
    shareLink(
      context,
      text: DeepLinkConfig.liveLink(session.id),
      subject: session.title,
    );
  }

  Future<void> _endSession() async {
    setState(() => _isEnding = true);
    final result = await _service.endSession(accessToken: _accessToken, sessionId: widget.sessionId);
    if (!mounted) return;
    setState(() => _isEnding = false);
    if (result.success) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
            builder: (_) => LiveSummaryScreen(sessionId: widget.sessionId)),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
    }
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
    _reconnectTimer?.cancel();
    _mediaRetryTimer?.cancel();
    _mediaStallTimer?.cancel();
    _auctionTicker?.cancel();
    _closeSocket();
    _broadcast?.dispose();
    _localRenderer.dispose();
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final confirmed = await _confirmEndOnBack();
        if (confirmed && mounted) await _endSession();
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              Positioned.fill(child: _buildLocalPreview()),
              if (_mediaDown && _mediaError == null)
                // The seller's own preview never stops, so without this
                // they would keep talking to nobody.
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      color: Colors.black54,
                      alignment: Alignment.center,
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: Colors.white),
                          SizedBox(height: 12),
                          Text('انقطع الاتصال — نعيد البث تلقائياً',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold)),
                          SizedBox(height: 4),
                          Text('المشاهدون ينتظرون، لا تُغلق الشاشة',
                              style: TextStyle(color: Colors.white70)),
                        ],
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                bottom: 140,
                width: 120,
                height: 320,
                child: FloatingHearts(key: _heartsKey),
              ),
              SafeArea(
                child: Column(
                  children: [
                    _buildTopBar(),
                    if (_liveAuction != null)
                      _buildAuctionBanner()
                    else if (_nowShowing != null)
                      _buildNowShowingBanner(),
                    const Spacer(),
                    LiveActivityTicker(key: _tickerKey),
                    const SizedBox(height: 4),
                    LiveCommentsPanel(
                      comments: _comments,
                      currentUserId: _currentUserId,
                      isModerator: true,
                      onSend: _sendComment,
                      onDelete: _deleteComment,
                      onBan: _banCommentAuthor,
                      onShare: _session == null ? null : _shareLive,
                      pinned: _pinned,
                      onPin: _pinComment,
                      onUnpin: _unpinComment,
                    ),
                    _buildBottomControls(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _confirmEndOnBack() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إنهاء البث؟'),
        content: const Text('سيتم إنهاء البث المباشر لجميع المشاهدين.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('تراجع')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إنهاء', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Widget _buildLocalPreview() {
    if (_mediaError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_mediaError!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
        ),
      );
    }
    if (_broadcast == null) {
      return const Center(child: CircularProgressIndicator(color: Colors.white));
    }
    return RTCVideoView(
      _localRenderer,
      // البائع يرى نفسه معكوساً على الكاميرا الأمامية كما في المرآة؛
      // المشاهدون يرون الصورة كما هي في الحالتين.
      mirror: _usingFrontCamera,
      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
    );
  }

  Widget _buildTopBar() {
    final session = _session!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: _isEnding ? null : () async {
              final confirmed = await _confirmEndOnBack();
              if (confirmed) await _endSession();
            },
            icon: const Icon(Icons.stop_circle, color: Colors.white),
            label: const Text('إنهاء', style: TextStyle(color: Colors.white)),
            style: TextButton.styleFrom(backgroundColor: AppColors.error.withValues(alpha: 0.85)),
          ),
          const Spacer(),
          // مع المؤشّرات لا في الأسفل: إبهام الباثّ يستقرّ هنا وهو ممسك
          // بالهاتف، وأسفل الشاشة مزدحم بالتعليقات وأزرار العرض.
          _CameraSwitchButton(
            front: _usingFrontCamera,
            busy: _switchingCamera,
            onTap: _switchCamera,
          ),
          const SizedBox(width: 6),
          _StatChip(icon: Icons.favorite, label: '${session.likesCount}'),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: _openViewersSheet,
            child: _StatChip(icon: Icons.visibility, label: '${session.currentViewerCount}'),
          ),
          const SizedBox(width: 6),
          const _LiveDot(),
        ],
      ),
    );
  }

  Widget _buildNowShowingBanner() {
    final item = _nowShowing!;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            item.isSoldOut ? Icons.block : Icons.campaign,
            color: item.isSoldOut ? AppColors.error : AppColors.gold,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.isSoldOut
                  ? '${item.itemTitle} — نفدت الكمية'
                  : '${item.itemTitle} — ${formatIqd(item.price)} (عربون ${formatIqd(item.depositAmount)})',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuctionBanner() {
    final auction = _liveAuction!;
    final remaining = auction.timeRemaining;
    final minutes = remaining.inMinutes.toString().padLeft(2, '0');
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.gavel, color: Colors.black87),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${auction.itemTitle} — السعر الحالي ${formatIqd(auction.currentPrice)}',
                  style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '$minutes:$seconds — ${auction.totalBids} مزايدة — عربون ${formatIqd(auction.bidDeposit)}',
                  style: const TextStyle(color: Colors.black87, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _isEndingAuction ? null : _endAuctionNow,
            style: TextButton.styleFrom(backgroundColor: Colors.black87),
            child: _isEndingAuction
                ? const SizedBox(
                    width: 14, height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('إنهاء الآن', style: TextStyle(color: Colors.white, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomControls() {
    final auctionActive = _liveAuction != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: auctionActive ? null : _openCatalogSheet,
                  icon: const Icon(Icons.storefront),
                  label: const Text('اعرض من منتجاتي'),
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

class _LiveDot extends StatelessWidget {
  const _LiveDot();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: AppColors.error, borderRadius: BorderRadius.circular(6)),
      child: const Text('مباشر', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
    );
  }
}

class _StatChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const _StatChip({required this.icon, required this.label});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: Colors.white),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
      ]),
    );
  }
}


/// مبدّل الكاميرا أثناء البث.
class _CameraSwitchButton extends StatelessWidget {
  final bool front;
  final bool busy;
  final VoidCallback onTap;

  const _CameraSwitchButton({
    required this.front,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: SizedBox(
          width: 34,
          height: 34,
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(9),
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              // الأيقونة تصف الفعل لا الحالة: من يرى «كاميرا أمامية»
              // لا يعرف أهي الحالية أم ما سينتقل إليه.
              : Tooltip(
                  message: front
                      ? 'التبديل إلى الكاميرا الخلفية'
                      : 'التبديل إلى الكاميرا الأمامية',
                  child: const Icon(Icons.cameraswitch_outlined,
                      color: Colors.white, size: 19),
                ),
        ),
      ),
    );
  }
}
