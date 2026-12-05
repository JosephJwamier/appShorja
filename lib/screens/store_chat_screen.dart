import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:marketplace_app/widgets/app_network_image.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/api_config.dart';
import '../models/chat.dart';
import '../models/product.dart';
import '../models/store.dart';
import '../providers/auth_provider.dart';
import '../services/api_client.dart';
import '../services/chat_service.dart';
import '../services/item_service.dart';
import '../services/notification_service.dart';
import '../theme/app_colors.dart';
import '../utils/formatters.dart';
import '../widgets/chat/chat_extras.dart';
import '../widgets/report_bottom_sheet.dart';
import 'product_details_screen.dart';
import '../utils/bidi.dart';
import '../widgets/system_nav_inset.dart';

/// In-app conversation thread (التواصل مع المتجر / الزبون).
/// History loads over REST; live messages are sent/received over the
/// WebSocket (`ws/chat/{chatId}/`), same pattern as AuctionDetailsScreen.
///
/// Three ways to open this screen:
/// - `store: Store` (from a store profile page) — resolves the chat id via
///   `createOrGetStoreChat`, as before.
/// - `chatId` + `title`/`avatarUrl` (from the conversations list) — the chat
///   already exists, so its id is used directly and `createOrGetStoreChat`
///   is skipped. Works for item-based and support chats too, since the
///   screen doesn't need to know which kind of chat it is once it has a
///   `chatId`.
/// - `isSupportChat: true` (from the account tab's "التواصل مع الدعم"
///   button) — resolves the chat id via `createOrGetSupportChat`; every
///   user has exactly one, so no id is needed up front.
class StoreChatScreen extends StatefulWidget {
  final Store? store;
  final int? chatId;
  final String? title;
  final String? avatarUrl;
  final bool isSupportChat;

  const StoreChatScreen({
    super.key,
    this.store,
    this.chatId,
    this.title,
    this.avatarUrl,
    this.isSupportChat = false,
  }) : assert(store != null || chatId != null || isSupportChat);

  @override
  State<StoreChatScreen> createState() => _StoreChatScreenState();
}

class _StoreChatScreenState extends State<StoreChatScreen>
    with WidgetsBindingObserver {
  final _service = ChatService();
  final _controller = TextEditingController();
  final _scrollController = ScrollController();

  WebSocketChannel? _channel;
  StreamSubscription? _subscription;

  /// «متصل» بعد رسالة `connected` من الخادم، لا لحظة فتح المقبس.
  bool _isConnected = false;

  /// المقبس مفتوح أو قيد الفتح.
  bool _socketLive = false;

  /// اتصلنا مرة على الأقل: كل اتصال بعدها يجلب ما فات أثناء الانقطاع.
  bool _everConnected = false;
  Timer? _reconnectTimer;
  Timer? _heartbeat;
  int _reconnectAttempts = 0;

  /// التطبيق في الواجهة: الرسائل الواصلة تُعدّ مقروءة، والمقبس مفتوح.
  /// في الخلفية يُغلق المقبس فيصل الإشعار بدل أن يظن الخادم أنك تقرأ.
  bool _foreground = true;

  /// أول رسالة لم تُقرأ عند الفتح — يُرسم فوقها فاصل «رسائل جديدة».
  int? _firstUnreadId;

  /// الرسالة التي أردّ عليها، أو التي أعدّلها.
  ChatMessage? _replyTo;
  ChatMessage? _editing;

  /// الفقاعات المعلّقة: إن لم يؤكدها الخادم خلال هذه المدة تصير «لم تُرسل».
  static const _confirmTimeout = Duration(seconds: 10);
  final Map<String, Timer> _pendingTimers = {};

  final List<ChatMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  bool _uploadingImage = false;
  String? _error;
  int? _myId;
  int? _chatId;
  String? _accessToken;
  Product? _item;
  final Set<int> _respondingToOffer = {};
  final Set<int> _redeemingOffer = {};
  bool _hasMoreMessages = false;
  bool _loadingOlderMessages = false;
  ChatConversation? _conversation;
  bool _blockedByMe = false;
  bool _canMessage = true;

  // مؤشر الكتابة: نُرسل حالتنا بعد تهدئة قصيرة (debounce) بدل كل ضغطة زر،
  // ونُخفي مؤشر الطرف الآخر تلقائياً إن لم يصل تحديث جديد خلال 5 ثوانٍ
  // (احتياطاً لحدث "توقف" مفقود، مثل إغلاق التطبيق فجأة أثناء الكتابة).
  bool _iAmTyping = false;
  Timer? _typingDebounce;
  bool _otherIsTyping = false;
  Timer? _otherTypingTimeout;

  // "متصل الآن": يبدأ من لقطة REST عند فتح المحادثة، ثم يتحدّث حيّاً عبر
  // حدث presence الذي يبثّه ChatConsumer عند اتصال/انقطاع الطرف الآخر.
  bool _otherOnline = false;

  /// عند الفتح عبر chatId فقط (كما من إشعار push) لا يُمرَّر عنوان جاهز —
  /// فنعتمد على `_conversation.displayTitle` بعد جلبه بدل ترك العنوان
  /// فارغاً بشكل دائم.
  bool get _isSupportChat => widget.isSupportChat || (_conversation?.isSupport ?? false);

  String get _title =>
      widget.store?.name ??
      widget.title ??
      _conversation?.displayTitle ??
      (_isSupportChat ? 'التواصل مع الدعم' : '');

  String? get _avatarUrl =>
      widget.store?.fullLogoUrl ?? widget.avatarUrl ?? _conversation?.displayAvatarUrl;

  @override
  void initState() {
    super.initState();
    _myId = context.read<AuthProvider>().user?.id;
    _controller.addListener(_onTextChanged);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final chatId = _chatId;
    if (chatId == null) return;
    if (state == AppLifecycleState.resumed) {
      if (_foreground) return;
      _foreground = true;
      // ما وصل أثناء الغياب، ثم الاتصال من جديد (وهو يعلّم المقروء).
      _connectWebSocket(chatId, _accessToken ?? '');
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (!_foreground) return;
      _foreground = false;
      _closeSocket();
    }
  }

  void _closeSocket() {
    _reconnectTimer?.cancel();
    _heartbeat?.cancel();
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
    _socketLive = false;
    if (mounted) setState(() => _isConnected = false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeat?.cancel();
    for (final t in _pendingTimers.values) {
      t.cancel();
    }
    _reconnectTimer?.cancel();
    _typingDebounce?.cancel();
    _otherTypingTimeout?.cancel();
    _subscription?.cancel();
    _channel?.sink.close();
    _controller.removeListener(_onTextChanged);
    _scrollController.removeListener(_onScroll);
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _loadingOlderMessages || !_hasMoreMessages) {
      return;
    }
    if (_scrollController.position.pixels <=
        _scrollController.position.minScrollExtent + 200) {
      _loadOlderMessages();
    }
  }

  Future<void> _loadOlderMessages() async {
    if (_messages.isEmpty || _accessToken == null || _chatId == null) return;
    setState(() => _loadingOlderMessages = true);

    final oldestId = _messages.first.id;
    final page = await _service.fetchOlderMessages(
      accessToken: _accessToken!,
      chatId: _chatId!,
      beforeMessageId: oldestId,
    );

    if (!mounted) return;
    if (page.results.isEmpty) {
      setState(() {
        _loadingOlderMessages = false;
        _hasMoreMessages = page.hasMore;
      });
      return;
    }

    // نحافظ على موضع التمرير المرئي: الرسائل الجديدة تُضاف أعلى القائمة،
    // فنُعوّض الفرق في ارتفاع المحتوى بعد إعادة البناء بدل القفز للأسفل.
    final oldExtent = _scrollController.position.maxScrollExtent;
    final oldPixels = _scrollController.position.pixels;
    setState(() {
      _messages.insertAll(0, page.results);
      _hasMoreMessages = page.hasMore;
      _loadingOlderMessages = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final newExtent = _scrollController.position.maxScrollExtent;
      _scrollController.jumpTo(oldPixels + (newExtent - oldExtent));
    });
  }

  void _onTextChanged() {
    if (!_isConnected || _channel == null) return;
    final hasText = _controller.text.trim().isNotEmpty;

    if (!hasText) {
      _typingDebounce?.cancel();
      if (_iAmTyping) {
        _iAmTyping = false;
        _sendTyping(false);
      }
      return;
    }

    if (!_iAmTyping) {
      _iAmTyping = true;
      _sendTyping(true);
    }
    _typingDebounce?.cancel();
    _typingDebounce = Timer(const Duration(seconds: 2), () {
      _iAmTyping = false;
      _sendTyping(false);
    });
  }

  void _sendTyping(bool isTyping) {
    try {
      _channel?.sink.add(jsonEncode({'type': 'typing', 'is_typing': isTyping}));
    } catch (_) {
      // اتصال منقطع لحظياً — لا داعٍ لإظهار خطأ لمجرد مؤشر الكتابة
    }
  }

  void _report() {
    final id = _conversation?.otherUserId;
    if (id == null) return;
    showReportSheet(context,
        targetType: 'user', targetId: id, targetLabel: _title);
  }

  Future<void> _toggleBlock() async {
    final chatId = _chatId;
    if (chatId == null) return;
    final block = !_blockedByMe;
    if (block) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('حظر المستخدم؟'),
            content: const Text(
              'لن يستطيع أيّ منكما مراسلة الآخر حتى تلغي الحظر. طلباتكما '
              'القائمة لا تتأثر.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: TextButton.styleFrom(foregroundColor: AppColors.error),
                child: const Text('حظر'),
              ),
            ],
          ),
        ),
      );
      if (sure != true) return;
    }
    final result = await _service.setBlocked(chatId, block);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(result.message)));
    if (!result.success) return;
    // What the server says now: lifting mine does not lift theirs.
    final full = await _service.fetchChat(
        accessToken: _accessToken ?? '', chatId: chatId);
    if (!mounted) return;
    setState(() {
      _blockedByMe = full?.blockedByMe ?? block;
      _canMessage = full?.canMessage ?? !block;
    });
  }

  Future<void> _init() async {
    final token = context.read<AuthProvider>().accessToken ?? '';
    _accessToken = token;

    int chatId;
    if (widget.chatId != null) {
      chatId = widget.chatId!;
    } else {
      final result = widget.isSupportChat
          ? await _service.createOrGetSupportChat(accessToken: token)
          : await _service.createOrGetStoreChat(
              accessToken: token, storeId: widget.store!.id);
      if (!mounted) return;

      if (!result.success || result.chat == null) {
        setState(() {
          _loading = false;
          _error = result.message;
        });
        return;
      }
      chatId = result.chat!.id;
      // بدء محادثة فعلية هو أول لحظة يصبح فيها إشعار "رسالة جديدة" مفيدًا —
      // نطلب إذن الإشعارات هنا بدل أول فتحة للتطبيق.
      NotificationService.requestPermissionIfNeeded();
    }
    _chatId = chatId;

    final full = await _service.fetchChat(accessToken: token, chatId: chatId);
    if (!mounted) return;

    setState(() {
      _loading = false;
      _conversation = full;
      _blockedByMe = full?.blockedByMe ?? false;
      _canMessage = full?.canMessage ?? true;
      _item = full?.item;
      _otherOnline = full?.otherUserOnline ?? false;
      _hasMoreMessages = full?.hasMoreMessages ?? false;
      _messages
        ..clear()
        ..addAll(full?.messages ?? []);
      _firstUnreadId = _messages
          .where((m) => m.senderId != _myId && m.senderId != null && !m.isRead)
          .map((m) => m.id)
          .firstOrNull;
    });
    _scrollToBottom();
    _connectWebSocket(chatId, token);
  }

  /// بعد عودة الاتصال: ما وصل أثناء الانقطاع يُدمج بالمعروض، بلا تكرار،
  /// وتبقى الفقاعات المعلّقة والفاشلة في آخره.
  Future<void> _resync() async {
    final chatId = _chatId;
    if (chatId == null) return;
    final full =
        await _service.fetchChat(accessToken: _accessToken ?? '', chatId: chatId);
    if (!mounted || full == null) return;
    setState(() {
      final local = _messages.where((m) => m.isPending || m.isFailed).toList();
      final fresh = {for (final m in full.messages) m.id: m};
      final earliest = full.messages.isEmpty ? null : full.messages.first.createdAt;
      final kept = _messages.where((m) =>
          !m.isPending &&
          !m.isFailed &&
          !fresh.containsKey(m.id) &&
          (earliest == null || m.createdAt.isBefore(earliest)));
      _messages
        ..clear()
        ..addAll(kept)
        ..addAll(full.messages)
        ..addAll(local.where((m) => !full.messages.any(
            (f) => f.senderId == _myId && f.content == m.content && m.isPending)));
      _otherOnline = full.otherUserOnline;
      _conversation = full;
      _canMessage = full.canMessage;
    });
    _scrollToBottom();
  }

  Future<void> _connectWebSocket(int chatId, String accessToken) async {
    if (!_foreground) return;
    _subscription?.cancel();
    _channel?.sink.close();
    // A token that may have expired while the screen sat open is renewed first.
    final token = await ApiClient.instance.freshAccessToken() ?? accessToken;
    if (!mounted || !_foreground) return;
    _accessToken = token;
    try {
      // The token in a header, not in the address, where access logs keep it.
      final url = Uri.parse(ApiConfig.wsUrl('/ws/chat/$chatId/'));
      _channel = IOWebSocketChannel.connect(
        url,
        headers: {'Authorization': 'Bearer $token'},
      );
      _socketLive = true;

      _subscription = _channel!.stream.listen(
        _handleMessage,
        onError: (_) => _onSocketClosed(chatId, token),
        onDone: () => _onSocketClosed(chatId, token),
      );
    } catch (_) {
      _socketLive = false;
      _scheduleReconnect(chatId, token);
    }
  }

  void _onSocketClosed(int chatId, String token) {
    _socketLive = false;
    _heartbeat?.cancel();
    if (mounted) setState(() => _isConnected = false);
    if (_foreground) _scheduleReconnect(chatId, token);
  }

  void _onConnected() {
    final reconnected = _everConnected;
    _everConnected = true;
    _reconnectAttempts = 0;
    setState(() => _isConnected = true);
    // The server counts this phone as reading the chat while it pings.
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) {
      try {
        _channel?.sink.add(jsonEncode({'type': 'ping'}));
      } catch (_) {}
    });
    if (reconnected) _resync();
  }

  /// A dropped connection is common on mobile networks — without this the
  /// chat just stops receiving new messages until the user manually leaves
  /// and reopens it. Backs off up to 30s so a genuinely offline device
  /// isn't hammered with reconnect attempts.
  void _scheduleReconnect(int chatId, String accessToken) {
    if (!mounted) return;
    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    final delaySeconds = [2, 4, 8, 16, 30][
        (_reconnectAttempts - 1).clamp(0, 4)];
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      // الرمز الذي فُتحت به المحادثة ينتهي بعد نصف ساعة، والخادم يرفض
      // اتصالاً برمز منتهٍ — _connectWebSocket يطلب رمزاً صالحاً أولاً.
      if (!mounted || _socketLive || !_foreground) return;
      _connectWebSocket(chatId, accessToken);
    });
  }

  void _handleMessage(dynamic raw) {
    try {
      final data = jsonDecode(raw as String) as Map<String, dynamic>;
      if (data['type'] == 'connected') {
        _onConnected();
      } else if (data['type'] == 'message') {
        final message = ChatMessage.fromWsEvent(data, myId: _myId);
        // Already shown (the REST reply to a resend, or a resync).
        if (_messages.any((m) => m.id == message.id)) return;
        setState(() {
          // إن كانت هذه رسالتي أنا، فهي صدى لرسالة أُدرجت محلياً فوراً عند
          // الإرسال (انظر _send) — نستبدل فقاعتها المعلّقة (بمعرّفها إن عاد،
          // وإلا أقدم معلّقة) بدل إضافة نسخة مكرّرة.
          var pendingIdx = -1;
          if (message.senderId == _myId) {
            final cid = message.clientId;
            pendingIdx = cid != null
                ? _messages.indexWhere((m) => m.clientId == cid)
                : -1;
            if (pendingIdx == -1) {
              pendingIdx = _messages.indexWhere(
                  (m) => (m.isPending || m.isFailed) && m.senderId == _myId);
            }
          }
          if (pendingIdx != -1) {
            final cid = _messages[pendingIdx].clientId;
            if (cid != null) _pendingTimers.remove(cid)?.cancel();
            _messages[pendingIdx] = message;
          } else {
            _messages.add(message);
          }
        });
        // Read where it lands: the other side's ticks turn, and the chat
        // does not come back unread after leaving it.
        if (message.senderId != _myId && _foreground) {
          try {
            _channel?.sink.add(jsonEncode({'type': 'read'}));
          } catch (_) {}
        }
        _scrollToBottom();
      } else if (data['type'] == 'offer_updated') {
        final id = data['message_id'] as int?;
        final idx = _messages.indexWhere((m) => m.id == id);
        if (idx != -1) {
          setState(() => _messages[idx] = _messages[idx].copyWith(
                offerStatus: data['offer_status'] as String?,
                offerExpiresAt:
                    DateTime.tryParse('${data['offer_expires_at'] ?? ''}'),
              ));
        }
      } else if (data['type'] == 'message_edited') {
        final id = data['message_id'] as int?;
        final idx = _messages.indexWhere((m) => m.id == id);
        if (idx != -1) {
          setState(() => _messages[idx] = _messages[idx].copyWith(
                content: data['content'] as String?,
                editedAt: DateTime.tryParse('${data['edited_at'] ?? ''}') ??
                    DateTime.now(),
              ));
        }
      } else if (data['type'] == 'message_deleted') {
        final id = data['message_id'] as int?;
        final idx = _messages.indexWhere((m) => m.id == id);
        if (idx != -1) {
          setState(() => _messages[idx] = _messages[idx].copyWith(
              content: '', isDeletedForEveryone: true, clearAttachment: true));
        }
      } else if (data['type'] == 'blocked') {
        // لم تُحفظ: تُزال الفقاعة المعلّقة ويُغلق حقل الكتابة.
        setState(() {
          _messages.removeWhere((m) => m.isPending && m.senderId == _myId);
          _canMessage = false;
        });
      } else if (data['type'] == 'typing') {
        // الخادم (ChatConsumer.typing_indicator) لا يعيد بثّ حدث الكتابة إلى
        // مُرسله، فأي حدث نستلمه هنا هو دوماً من الطرف الآخر.
        _handleTypingEvent(data['is_typing'] as bool? ?? false);
      } else if (data['type'] == 'messages_read') {
        // بُثّ عند اتصال الطرف الآخر أو فتحه للمحادثة (mark_messages_read
        // على الخادم) — نُحدّث رسائلي أنا فقط إلى "مقروءة" محلياً.
        final readerId = data['reader_id'] as int?;
        if (readerId != null && readerId != _myId) {
          setState(() {
            for (var i = 0; i < _messages.length; i++) {
              if (_messages[i].senderId == _myId && !_messages[i].isRead) {
                _messages[i] = _messages[i].copyWith(isRead: true);
              }
            }
          });
        }
      } else if (data['type'] == 'presence') {
        // الخادم (ChatConsumer.presence_update) لا يعيد بثّ هذا الحدث إلى
        // مُرسله، فأي حدث نستلمه هنا هو دوماً من الطرف الآخر.
        final userId = data['user_id'] as int?;
        if (userId != null && userId != _myId) {
          setState(() => _otherOnline = data['is_online'] as bool? ?? false);
        }
      }
    } catch (_) {
      // تجاهل الرسائل غير المفهومة
    }
  }

  void _handleTypingEvent(bool isTyping) {
    _otherTypingTimeout?.cancel();
    setState(() => _otherIsTyping = isTyping);
    if (isTyping) {
      _scrollToBottom();
      _otherTypingTimeout = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _otherIsTyping = false);
      });
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    if (_editing != null) {
      await _saveEdit(text);
      return;
    }
    final replyTo = _replyTo;

    // صدى محلي فوري: بدون هذا، كانت رسالتي لا تظهر عندي إلا بعد رحلة كاملة
    // (أنا → الخادم → بثّ إلى المجموعة → عودة إلى اتصالي أنا)، بينما الطرف
    // الآخر يراها بعد نصف هذه الرحلة فقط (الخادم → هو) — فتظهر عنده أولاً.
    // تُستبدل هذه الفقاعة المؤقتة بالرسالة الفعلية فور وصول صداها (انظر
    // _handleMessage)، فتتحوّل أيقونة الساعة إلى علامة إرسال/قراءة حقيقية.
    final pendingId = -DateTime.now().microsecondsSinceEpoch;
    final clientId = 'c$pendingId';
    final optimistic = ChatMessage.pending(
      id: pendingId,
      senderId: _myId,
      content: text,
      clientId: clientId,
      replyTo: replyTo == null ? null : ChatReplyRef.of(replyTo),
    );

    setState(() {
      _messages.add(optimistic);
      _replyTo = null;
    });
    _scrollToBottom();
    _controller.clear();
    await _deliver(optimistic, replyTo?.id);
  }

  /// يوصل فقاعة معلّقة: عبر الاتصال المباشر إن كان قائماً، وإلا عبر REST.
  /// ما لم يؤكده الخادم خلال [_confirmTimeout] يصير «لم تُرسل».
  Future<void> _deliver(ChatMessage pending, int? replyToId) async {
    final clientId = pending.clientId!;
    if (_isConnected && _channel != null) {
      try {
        _channel!.sink.add(jsonEncode({
          'type': 'message',
          'message': pending.content,
          'client_id': clientId,
          'reply_to': ?replyToId,
        }));
        _pendingTimers[clientId]?.cancel();
        _pendingTimers[clientId] = Timer(_confirmTimeout, () {
          _pendingTimers.remove(clientId);
          _markFailed(clientId);
        });
        return;
      } catch (_) {
        // The socket is gone: fall through to REST.
      }
    }
    final chatId = _chatId;
    if (chatId == null) return _markFailed(clientId);
    final result = await _service.sendTextMessage(
      chatId: chatId,
      content: pending.content,
      replyToId: replyToId,
    );
    if (!mounted) return;
    final sent = result.sent;
    if (!result.success || sent == null) {
      _markFailed(clientId);
      if (result.message.isNotEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(result.message)));
      }
      return;
    }
    setState(() {
      final idx = _messages.indexWhere((m) => m.clientId == clientId);
      final already = _messages.any((m) => m.id == sent.id);
      if (idx != -1) {
        if (already) {
          _messages.removeAt(idx);
        } else {
          _messages[idx] = sent;
        }
      } else if (!already) {
        _messages.add(sent);
      }
    });
  }

  void _markFailed(String clientId) {
    if (!mounted) return;
    final idx = _messages.indexWhere((m) => m.clientId == clientId && m.isPending);
    if (idx == -1) return;
    setState(() => _messages[idx] =
        _messages[idx].copyWith(isPending: false, isFailed: true));
  }

  Future<void> _retry(ChatMessage failed) async {
    final idx = _messages.indexWhere((m) => m.clientId == failed.clientId);
    if (idx == -1) return;
    final again = failed.copyWith(isPending: true, isFailed: false);
    setState(() => _messages[idx] = again);
    await _deliver(again, failed.replyTo?.id);
  }

  Future<void> _saveEdit(String text) async {
    final editing = _editing!;
    if (text == editing.content) {
      setState(() => _editing = null);
      _controller.clear();
      return;
    }
    setState(() => _sending = true);
    final result =
        await _service.editMessage(messageId: editing.id, content: text);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (result.success) {
        final idx = _messages.indexWhere((m) => m.id == editing.id);
        if (idx != -1) {
          _messages[idx] =
              _messages[idx].copyWith(content: text, editedAt: DateTime.now());
        }
        _editing = null;
        _controller.clear();
      }
    });
    if (!result.success) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(result.message)));
    }
  }

  Future<void> _pickQuickReply() async {
    final reply = await showQuickRepliesSheet(context, asSeller: _iAmSeller);
    if (reply == null || !mounted) return;
    _controller.text = reply;
    _controller.selection =
        TextSelection.collapsed(offset: _controller.text.length);
  }

  /// أنا البائع في هذه المحادثة: صاحب المنتج، أو صاحب المتجر.
  bool get _iAmSeller =>
      (_item != null && _item!.owner.id == _myId) ||
      (_conversation?.isOwnStore ?? false);

  String _quoteName(ChatReplyRef r) =>
      r.senderId != null && r.senderId == _myId ? 'أنت' : (r.senderName.isEmpty ? _title : r.senderName);

  Future<void> _counterOffer(ChatMessage m) async {
    final amount =
        await showCounterOfferDialog(context, buyerOffer: m.offerAmount ?? 0);
    if (amount == null || !mounted) return;
    setState(() => _respondingToOffer.add(m.id));
    final result = await _service.counterOffer(messageId: m.id, amount: amount);
    if (!mounted) return;
    setState(() {
      _respondingToOffer.remove(m.id);
      if (result.success) {
        final idx = _messages.indexWhere((msg) => msg.id == m.id);
        if (idx != -1) {
          _messages[idx] = _messages[idx].copyWith(offerStatus: 'countered');
        }
      }
    });
    if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result.message), backgroundColor: AppColors.error));
    }
  }

  Future<void> _pickAndSendImage() async {
    if (_uploadingImage || _chatId == null || _accessToken == null) return;

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('من المعرض'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('التقاط صورة'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final image = await ImagePicker().pickImage(source: source, imageQuality: 80, maxWidth: 2000);
    if (image == null || !mounted) return;

    setState(() => _uploadingImage = true);
    final result = await _service.sendImageMessage(
      accessToken: _accessToken!,
      chatId: _chatId!,
      image: image,
    );
    if (!mounted) return;
    setState(() => _uploadingImage = false);

    if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message.isEmpty ? 'تعذّر إرسال الصورة' : result.message)),
      );
    } else if (!_isConnected) {
      // No socket to echo it back: read it from the server.
      _resync();
    }
  }

  Future<void> _respondToOffer(ChatMessage m, {required bool accept}) async {
    if (_accessToken == null || _respondingToOffer.contains(m.id)) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _respondingToOffer.add(m.id));

    final result = accept
        ? await _service.acceptOffer(accessToken: _accessToken!, messageId: m.id)
        : await _service.rejectOffer(accessToken: _accessToken!, messageId: m.id);

    if (!mounted) return;
    setState(() {
      _respondingToOffer.remove(m.id);
      if (result.success) {
        final idx = _messages.indexWhere((msg) => msg.id == m.id);
        if (idx != -1) {
          _messages[idx] = _messages[idx]
              .copyWith(offerStatus: accept ? 'accepted' : 'rejected');
        }
      }
    });

    if (!result.success) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(result.message.isEmpty ? 'تعذّر تنفيذ الطلب' : result.message),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Future<void> _useOffer(ChatMessage m) async {
    if (_accessToken == null || _item == null || _redeemingOffer.contains(m.id)) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _redeemingOffer.add(m.id));

    final listing = await ItemService()
        .fetchListingByItemId(accessToken: _accessToken!, itemId: _item!.id);

    if (!mounted) return;
    setState(() => _redeemingOffer.remove(m.id));

    if (listing == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('لا يوجد عرض سعر ثابت لهذا المنتج'),
          backgroundColor: AppColors.error,
        ),
      );
      return;
    }

    navigator.push(
      MaterialPageRoute(
        builder: (_) => ProductDetailsScreen(
          listing: listing,
          acceptedOfferMessageId: m.id,
          acceptedOfferAmount: m.offerAmount,
          acceptedOfferQuantity: m.offerQuantity,
          acceptedOfferVariantId: m.offerVariantId,
        ),
      ),
    );
  }

  void _openImageViewer(String url) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NavStripColor(
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
            body: Center(
              child: InteractiveViewer(
                child: AppNetworkImage(url),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _isSameDay(DateTime a, DateTime b) {
    final la = a.toLocal();
    final lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  Widget _dateSeparator(DateTime dt) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            dayLabelAr(dt),
            style: const TextStyle(
                fontSize: 11.5, color: AppColors.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.surfaceContainerLowest,
        appBar: AppBar(
          backgroundColor: AppColors.surfaceContainerLowest,
          foregroundColor: AppColors.onSurface,
          elevation: 0,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(height: 1, color: AppColors.surfaceContainerHigh),
          ),
          title: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: AppColors.surfaceContainer,
                    backgroundImage: _avatarUrl != null
                        ? CachedNetworkImageProvider(_avatarUrl!)
                        : null,
                    child: _avatarUrl == null
                        ? Icon(
                            _isSupportChat ? Icons.support_agent : Icons.store,
                            size: 18,
                            color: AppColors.onSurfaceVariant)
                        : null,
                  ),
                  if (_otherOnline && !_isSupportChat)
                    Positioned(
                      bottom: -1,
                      left: -1,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: AppColors.surfaceContainerLowest, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _title,
                      textDirection: titleDirectionOf(_title),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (_otherIsTyping)
                      const Text(
                        'يكتب الآن...',
                        style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600),
                      )
                    else if (_otherOnline && !_isSupportChat)
                      const Text(
                        'متصل الآن',
                        style: TextStyle(fontSize: 11.5, color: AppColors.success),
                      )
                    else if (_conversation?.otherUserLastSeen != null &&
                        !_isSupportChat)
                      Text(
                        lastSeenText(_conversation!.otherUserLastSeen!),
                        style: const TextStyle(
                            fontSize: 11.5, color: AppColors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (_conversation != null && !_isSupportChat)
              PopupMenuButton<String>(
                onSelected: (value) =>
                    value == 'report' ? _report() : _toggleBlock(),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'block',
                    child: Text(_blockedByMe ? 'إلغاء الحظر' : 'حظر المستخدم'),
                  ),
                  const PopupMenuItem(
                    value: 'report',
                    child: Text('إبلاغ عن المستخدم'),
                  ),
                ],
              ),
          ],
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: AppColors.error),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(_error!, textAlign: TextAlign.center),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _loading = true;
                  _error = null;
                });
                _init();
              },
              child: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              _messages.isEmpty
                  ? Center(
                      child: Text(
                        _isSupportChat
                            ? 'ابدأ المحادثة مع الدعم'
                            : 'ابدأ المحادثة مع المتجر',
                        style:
                            const TextStyle(color: AppColors.onSurfaceVariant),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.all(16),
                      itemCount: _messages.length + (_otherIsTyping ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i == _messages.length) {
                          // مؤشر الكتابة كفقاعة في المحادثة نفسها بدل الاكتفاء
                          // بسطر صغير تحت العنوان — أوضح بكثير وأصعب تفويتاً،
                          // وهو الشكل المعتاد في تطبيقات المحادثة.
                          return const _TypingBubble();
                        }
                        final m = _messages[i];
                        final isMine = _myId != null && m.senderId == _myId;
                        final showDateSeparator = i == 0 ||
                            !_isSameDay(
                                _messages[i - 1].createdAt, m.createdAt);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showDateSeparator) _dateSeparator(m.createdAt),
                            if (m.id == _firstUnreadId) const UnreadDivider(),
                            _bubble(m, isMine),
                          ],
                        );
                      },
                    ),
              if (_loadingOlderMessages)
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ),
        ),
        if (_canMessage)
          _inputBar()
        else
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _blockedByMe
                          ? 'حظرتَ هذا المستخدم'
                          : 'لا يمكن إرسال رسائل في هذه المحادثة',
                      style: const TextStyle(color: AppColors.onSurfaceVariant),
                    ),
                  ),
                  if (_blockedByMe)
                    TextButton(
                      onPressed: _toggleBlock,
                      child: const Text('إلغاء الحظر'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _bubble(ChatMessage m, bool isMine) {
    if (m.isOffer) return _offerCard(m, isMine);
    if (m.isDeletedForEveryone) return _deletedBubble(m, isMine);
    final hasImage = m.attachmentUrl != null;
    // "الخاصة بي" على اليمين والطرف الآخر على اليسار (كما في واتساب/تيليجرام)
    // — هذه هي القناعة السائدة حتى في الواجهات العربية، بعكس ما كان مطبّقاً
    // سابقاً. زاوية علوية صغيرة (4) على جهة الفقاعة الملاصقة لحافة الشاشة
    // تُحاكي شكل "الذيل" المعتاد في فقاعات المحادثة.
    return Align(
      key: ValueKey(m.id),
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: m.isFailed ? () => _retry(m) : null,
        onLongPress: (m.isPending || m.isFailed || m.senderId == null)
            ? null
            : () => _showMessageActions(m, isMine),
        child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: hasImage
            ? const EdgeInsets.all(6)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.75),
        decoration: BoxDecoration(
          color: isMine
              ? AppColors.primary
              : (hasImage
                  ? AppColors.surfaceContainerHigh
                  : AppColors.surfaceContainer),
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(isMine ? 4 : 18),
            topLeft: Radius.circular(isMine ? 18 : 4),
            bottomRight: const Radius.circular(18),
            bottomLeft: const Radius.circular(18),
          ),
        ),
        child: Column(
          // "start" لا "stretch": الأخيرة كانت تُجبر كل فقاعة على أخذ كامل
          // الحدّ الأقصى (75% من عرض الشاشة) بصرف النظر عن طول الرسالة —
          // Column مع crossAxisAlignment.stretch يمرّر عرضاً مُلزَماً
          // (tightFor) لكل الأبناء يساوي أقصى عرض للأب، فتتمدّد الفقاعة
          // دوماً حتى لو كانت الرسالة كلمة واحدة. مع end تحتوي الفقاعة على
          // حجم أعرض أبنائها فقط (الرسالة نفسها عادةً) وتتمدّد فقط عند
          // الحاجة الفعلية (نص طويل يلتفّ لعدّة أسطر أو صورة).
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (m.replyTo != null)
              ChatQuote(
                reply: m.replyTo!,
                nameOf: _quoteName,
                onPrimary: isMine,
              ),
            if (hasImage)
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: GestureDetector(
                    onTap: () => _openImageViewer(m.attachmentUrl!),
                    child: SizedBox(
                      width: 200,
                      height: 200,
                      child: AppNetworkImage(
                        m.attachmentUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: AppColors.surfaceContainer,
                          alignment: Alignment.center,
                          child: const Icon(Icons.broken_image_outlined,
                              color: AppColors.onSurfaceVariant),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (m.content.isNotEmpty)
              Padding(
                padding: hasImage
                    ? const EdgeInsets.fromLTRB(8, 8, 8, 4)
                    : EdgeInsets.zero,
                child: Text(
                  m.content,
                  textDirection: textDirectionOf(m.content),
                  style: TextStyle(
                    color: isMine ? AppColors.onPrimary : AppColors.onSurface,
                    fontSize: 14,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (m.editedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Text(
                        'معدّلة',
                        style: TextStyle(
                          fontSize: 10,
                          fontStyle: FontStyle.italic,
                          color: (isMine
                                  ? AppColors.onPrimary
                                  : AppColors.onSurfaceVariant)
                              .withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  Text(
                    m.isFailed ? 'لم تُرسل — اضغط لإعادة الإرسال' : shortTime(m.createdAt),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: m.isFailed ? FontWeight.bold : null,
                      color: (isMine
                              ? AppColors.onPrimary
                              : AppColors.onSurfaceVariant)
                          .withValues(alpha: 0.8),
                    ),
                  ),
                  if (isMine) ...[
                    const SizedBox(width: 4),
                    Icon(
                      m.isFailed
                          ? Icons.error_outline
                          : m.isPending
                              ? Icons.access_time
                              : (m.isRead ? Icons.done_all : Icons.done),
                      size: 14,
                      color: AppColors.onPrimary.withValues(
                          alpha: m.isPending ? 0.5 : (m.isRead || m.isFailed ? 1 : 0.65)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _deletedBubble(ChatMessage m, bool isMine) {
    return Align(
      key: ValueKey(m.id),
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.outlineVariant),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.block, size: 14, color: AppColors.onSurfaceVariant),
            const SizedBox(width: 6),
            const Text('حُذفت هذه الرسالة',
                style: TextStyle(
                    fontSize: 13,
                    fontStyle: FontStyle.italic,
                    color: AppColors.onSurfaceVariant)),
            const SizedBox(width: 8),
            Text(shortTime(m.createdAt),
                style: const TextStyle(
                    fontSize: 10.5, color: AppColors.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  Future<void> _showMessageActions(ChatMessage m, bool isMine) async {
    final canEditNow = isMine &&
        m.canEdit &&
        DateTime.now().difference(m.createdAt) < const Duration(minutes: 15);
    final canDeleteForAll = isMine &&
        m.canDeleteForEveryone &&
        DateTime.now().difference(m.createdAt) < const Duration(minutes: 60);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Wrap(
            children: [
              if (_canMessage)
                ListTile(
                  leading: const Icon(Icons.reply),
                  title: const Text('ردّ'),
                  onTap: () => Navigator.pop(ctx, 'reply'),
                ),
              if (canEditNow && _canMessage)
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('تعديل'),
                  onTap: () => Navigator.pop(ctx, 'edit'),
                ),
              if (canDeleteForAll)
                ListTile(
                  leading: const Icon(Icons.delete_forever_outlined,
                      color: AppColors.error),
                  title: const Text('حذف للجميع',
                      style: TextStyle(color: AppColors.error)),
                  onTap: () => Navigator.pop(ctx, 'delete_all'),
                ),
              if (isMine)
                ListTile(
                  leading:
                      const Icon(Icons.delete_outline, color: AppColors.error),
                  title: const Text('حذف لي فقط',
                      style: TextStyle(color: AppColors.error)),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'reply':
        setState(() {
          _replyTo = m;
          _editing = null;
        });
      case 'edit':
        setState(() {
          _editing = m;
          _replyTo = null;
          _controller.text = m.content;
          _controller.selection =
              TextSelection.collapsed(offset: _controller.text.length);
        });
      case 'delete_all':
        _deleteMessage(m, forEveryone: true);
      case 'delete':
        _deleteMessage(m);
    }
  }

  Future<void> _deleteMessage(ChatMessage m, {bool forEveryone = false}) async {
    if (_accessToken == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(forEveryone ? 'حذف للجميع' : 'حذف لي فقط'),
          content: Text(forEveryone
              ? 'ستُحذف الرسالة من محادثتك ومحادثة الطرف الآخر.'
              : 'ستختفي الرسالة من محادثتك فقط، وتبقى عند الطرف الآخر.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('تراجع'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('حذف', style: TextStyle(color: AppColors.error)),
            ),
          ],
        ),
      ),
    );
    if (confirm != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final result = await _service.deleteMessage(
        accessToken: _accessToken!, messageId: m.id, forEveryone: forEveryone);

    if (!mounted) return;
    if (result.success) {
      setState(() {
        if (forEveryone) {
          final idx = _messages.indexWhere((msg) => msg.id == m.id);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
                content: '', isDeletedForEveryone: true, clearAttachment: true);
          }
        } else {
          _messages.removeWhere((msg) => msg.id == m.id);
        }
      });
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(result.message.isEmpty ? 'تعذّر حذف الرسالة' : result.message),
          backgroundColor: AppColors.error,
        ),
      );
    }
  }

  Widget _offerCard(ChatMessage m, bool isMine) {
    final expired = m.offerStatus == 'expired' ||
        ((m.offerStatus == 'pending' || m.offerStatus == 'accepted') &&
            m.offerExpired &&
            !m.isRedeemed);
    final statusInfo = expired
        ? (label: 'انتهت مدته', color: AppColors.onSurfaceVariant)
        : switch (m.offerStatus) {
            'accepted' => (label: 'مقبول', color: AppColors.success),
            'rejected' => (label: 'مرفوض', color: AppColors.error),
            'countered' => (label: 'ردّ البائع بعرض', color: AppColors.tertiary),
            _ => (label: 'بانتظار الرد', color: AppColors.tertiary),
          };
    // The side that did not make the offer answers it.
    final canRespond = !isMine && m.offerStatus == 'pending' && !expired;
    final canCounter = canRespond && !m.isCounterOffer && _iAmSeller;
    // The buyer uses an accepted price: their own offer, or the seller's counter.
    final iAmBuyerOfIt = m.isCounterOffer ? !isMine : isMine;
    final clock = (m.offerStatus == 'pending' || m.offerStatus == 'accepted') &&
            !m.isRedeemed
        ? offerClockText(m)
        : null;
    final responding = _respondingToOffer.contains(m.id);

    return Align(
      key: ValueKey(m.id),
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.tertiaryContainer, width: 1.4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.local_offer_outlined,
                    size: 15, color: AppColors.tertiary),
                const SizedBox(width: 6),
                Text(m.isCounterOffer ? 'عرض مضاد من البائع' : 'عرض سعر',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.tertiary)),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusInfo.color.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(statusInfo.label,
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: statusInfo.color)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_item != null)
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: _item!.firstImage != null
                          ? AppNetworkImage(_item!.firstImage!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                  color: AppColors.surfaceContainer))
                          : Container(color: AppColors.surfaceContainer),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_item!.title,
                        textDirection: titleDirectionOf(_item!.title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.onSurface)),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text('الكمية: ${m.offerQuantity ?? 1}',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.onSurfaceVariant)),
                const Spacer(),
                Text(
                  formatIqd(m.offerAmount ?? 0),
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryContainer),
                ),
              ],
            ),
            if (clock != null && !expired)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    const Icon(Icons.schedule,
                        size: 13, color: AppColors.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(clock,
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.onSurfaceVariant)),
                  ],
                ),
              ),
            if (canCounter) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: responding ? null : () => _counterOffer(m),
                icon: const Icon(Icons.swap_horiz, size: 16),
                label: const Text('عرض مضاد'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
            if (canRespond) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          responding ? null : () => _respondToOffer(m, accept: false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.error,
                        side: const BorderSide(color: AppColors.error),
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Text('رفض'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed:
                          responding ? null : () => _respondToOffer(m, accept: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.success,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: responding
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Text('قبول'),
                    ),
                  ),
                ],
              ),
            ],
            if (iAmBuyerOfIt &&
                m.offerStatus == 'accepted' &&
                !m.isRedeemed &&
                !expired) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _redeemingOffer.contains(m.id)
                      ? null
                      : () => _useOffer(m),
                  icon: _redeemingOffer.contains(m.id)
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.shopping_bag_outlined, size: 16),
                  label: const Text('احجز بهذا السعر'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryContainer,
                    visualDensity: VisualDensity.compact,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  shortTime(m.createdAt),
                  style: const TextStyle(
                      fontSize: 10.5, color: AppColors.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inputBar() {
    final banner = _editing != null
        ? ChatComposerBanner(
            icon: Icons.edit_outlined,
            title: 'تعديل الرسالة',
            text: _editing!.content,
            onClose: () => setState(() {
              _editing = null;
              _controller.clear();
            }),
          )
        : _replyTo != null
            ? ChatComposerBanner(
                icon: Icons.reply,
                title: 'ردّ على ${isolate(_quoteName(ChatReplyRef.of(_replyTo!)))}',
                text: ChatReplyRef.of(_replyTo!).preview,
                onClose: () => setState(() => _replyTo = null),
              )
            : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [?banner, _composer()],
    );
  }

  Widget _composer() {
    final outlineFaint = AppColors.outline.withValues(alpha: 0.3);
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          border: Border(top: BorderSide(color: AppColors.surfaceContainerHigh)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!_isSupportChat)
              IconButton(
                onPressed: _pickQuickReply,
                tooltip: 'ردود سريعة',
                icon: const Icon(Icons.bolt_outlined, color: AppColors.primary),
              ),
            Expanded(
              child: TextField(
                controller: _controller,
                textDirection: TextDirection.rtl,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                decoration: InputDecoration(
                  // Sending works without the live connection too (REST).
                  hintText: 'اكتب رسالة...',
                  filled: false,
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  suffixIcon: _uploadingImage
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          onPressed: _pickAndSendImage,
                          icon: const Icon(Icons.image_outlined,
                              color: AppColors.primary),
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide(color: outlineFaint),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide(color: outlineFaint),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide:
                        BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
                  ),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _send,
              child: Container(
                width: 46,
                height: 46,
                decoration: const BoxDecoration(
                    color: AppColors.primary, shape: BoxShape.circle),
                child: _sending
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.onPrimary),
                      )
                    : Icon(_editing != null ? Icons.check : Icons.send,
                        color: AppColors.onPrimary, size: 20),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "يكتب الآن..." كفقاعة بثلاث نقاط متحرّكة بنفس تصميم فقاعة الرسالة
/// المستلمة — أوضح للمستخدم من سطر صغير تحت العنوان وحده.
class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(4),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(18),
          ),
        ),
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (i) {
                // كل نقطة تنبض بعد سابقتها بفارق ثلث الدورة، فتُعطي إحساس
                // موجة متتابعة بدل نبض متزامن.
                final t = (_controller.value - (i * 1 / 3)) % 1.0;
                final opacity = 0.3 + 0.7 * (1 - (t - 0.5).abs() * 2).clamp(0.0, 1.0);
                return Padding(
                  padding: EdgeInsets.only(left: i == 2 ? 0 : 4),
                  child: Opacity(
                    opacity: opacity,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: AppColors.onSurfaceVariant,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                );
              }),
            );
          },
        ),
      ),
    );
  }
}
