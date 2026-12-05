import 'package:flutter/material.dart';
import '../../models/live_comment.dart';
import '../../theme/app_colors.dart';
import '../../utils/bidi.dart';

/// Presentational live-comments overlay (pinned comment, list, quick replies,
/// input) shared by the broadcast and viewer screens. All state (the comment
/// list, WebSocket, sending) is owned by the parent screen.
///
/// The feed is anchored to the bottom, like TikTok's: the list is reversed,
/// so the newest comment always sits just above the input — even when the
/// stream has only one — and older ones climb and fade out at the top. A
/// viewer who scrolled up to read is left there; a «تعليقات جديدة» chip
/// takes them back down.
class LiveCommentsPanel extends StatefulWidget {
  final List<LiveComment> comments;
  final int? currentUserId;
  final bool isModerator;
  final ValueChanged<String> onSend;
  final ValueChanged<LiveComment>? onDelete;
  final ValueChanged<LiveComment>? onBan;
  final bool canComment;

  /// مشاركة رابط البثّ. اختياري: مُضيفٌ لا يمرّره لا يعرض الزرّ بدل أن
  /// يعرض زرّاً لا يفعل شيئاً.
  final VoidCallback? onShare;

  /// التعليق المثبّت أعلى القائمة، وأدوات التثبيت (للتاجر والمشرفين).
  final LiveComment? pinned;
  final ValueChanged<LiveComment>? onPin;
  final VoidCallback? onUnpin;

  /// ردود بضغطة واحدة فوق حقل الكتابة: كثيرون لا يكتبون لكنهم يضغطون.
  final List<String> quickReplies;

  const LiveCommentsPanel({
    super.key,
    required this.comments,
    required this.currentUserId,
    this.isModerator = false,
    required this.onSend,
    this.onShare,
    this.onDelete,
    this.onBan,
    this.canComment = true,
    this.pinned,
    this.onPin,
    this.onUnpin,
    this.quickReplies = const [],
  });

  @override
  State<LiveCommentsPanel> createState() => _LiveCommentsPanelState();
}

class _LiveCommentsPanelState extends State<LiveCommentsPanel> {
  static const _maxVisible = 60;
  static const _transitionDuration = Duration(milliseconds: 320);

  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _listKey = GlobalKey<AnimatedListState>();

  /// Newest first: index 0 is the bottom row of the reversed list.
  late final List<LiveComment> _displayed;

  /// Arrived while the viewer was reading further up.
  int _unseen = 0;

  bool get _atBottom =>
      !_scrollController.hasClients || _scrollController.offset <= 24;

  @override
  void initState() {
    super.initState();
    final start = widget.comments.length > _maxVisible
        ? widget.comments.length - _maxVisible
        : 0;
    _displayed = widget.comments.sublist(start).reversed.toList();
    _scrollController.addListener(() {
      if (_unseen > 0 && _atBottom) setState(() => _unseen = 0);
    });
  }

  @override
  void didUpdateWidget(covariant LiveCommentsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newIds = widget.comments.map((c) => c.id).toSet();
    final displayedIds = _displayed.map((c) => c.id).toSet();

    // Comments removed upstream (moderator delete / comment_deleted event).
    for (final id in displayedIds.difference(newIds)) {
      final index = _displayed.indexWhere((c) => c.id == id);
      if (index == -1) continue;
      final removed = _displayed.removeAt(index);
      _listKey.currentState?.removeItem(
        index,
        (context, animation) => _buildItem(removed, animation),
        duration: _transitionDuration,
      );
    }

    // New comments, oldest of them first so the newest lands at index 0.
    // A large batch (history load) goes in instantly; live ones animate.
    final added =
        widget.comments.where((c) => !displayedIds.contains(c.id)).toList();
    final isBulkLoad = added.length > 3;
    final wasAtBottom = _atBottom;
    for (final comment in added) {
      _displayed.insert(0, comment);
      _listKey.currentState?.insertItem(
        0,
        duration: isBulkLoad ? Duration.zero : _transitionDuration,
      );
    }

    // Cap the buffer: the oldest, already faded at the top, is dropped.
    while (_displayed.length > _maxVisible) {
      final last = _displayed.length - 1;
      _displayed.removeAt(last);
      _listKey.currentState?.removeItem(
        last,
        (context, animation) => const SizedBox.shrink(),
        duration: Duration.zero,
      );
    }

    if (added.isNotEmpty && !wasAtBottom && !isBulkLoad) {
      setState(() => _unseen += added.length);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _submit([String? quick]) {
    final text = (quick ?? _controller.text).trim();
    if (text.isEmpty) return;
    widget.onSend(text);
    if (quick == null) _controller.clear();
    _jumpToNewest();
  }

  void _jumpToNewest() {
    setState(() => _unseen = 0);
    if (_scrollController.hasClients) {
      _scrollController.animateTo(0,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  bool _canDelete(LiveComment c) =>
      widget.onDelete != null &&
      (widget.isModerator || c.userId == widget.currentUserId);

  bool _canBan(LiveComment c) =>
      widget.onBan != null && widget.isModerator && c.userId != widget.currentUserId;

  bool _canPin() => widget.onPin != null && widget.isModerator;

  /// Long press: the comment's actions in a sheet, instead of small icons on
  /// every row that crowd the text and get pressed by mistake.
  Future<void> _openActions(LiveComment comment) async {
    final actions = <(IconData, String, VoidCallback)>[
      if (_canPin()) (Icons.push_pin_outlined, 'تثبيت أعلى التعليقات', () => widget.onPin!(comment)),
      if (_canDelete(comment)) (Icons.delete_outline, 'حذف التعليق', () => widget.onDelete!(comment)),
      if (_canBan(comment)) (Icons.block, 'حظر ${isolate(comment.username)}', () => widget.onBan!(comment)),
    ];
    if (actions.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => Directionality(
        textDirection: TextDirection.rtl,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(comment.content,
                textDirection: textDirectionOf(comment.content),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              for (final a in actions)
                ListTile(
                  leading: Icon(a.$1),
                  title: Text(a.$2),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    a.$3();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  static const _nameColors = [
    Color(0xFF7FDBFF), Color(0xFFFFB86C), Color(0xFFB9F18D), Color(0xFFFF9AC1),
    Color(0xFFC3A6FF), Color(0xFF8BE9FD), Color(0xFFFFE08A),
  ];

  /// Each commenter keeps one colour for the whole stream, so a
  /// conversation between two people can be followed at a glance.
  static Color _colorFor(int userId) => _nameColors[userId.abs() % _nameColors.length];

  static const _textShadow = [Shadow(blurRadius: 3, color: Colors.black87)];

  Widget _avatar(LiveComment c, {double size = 26}) {
    final letter = c.username.isEmpty ? '؟' : c.username.characters.first.toUpperCase();
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: c.isHost ? AppColors.gold : _colorFor(c.userId).withValues(alpha: 0.85),
      child: Text(letter,
          style: TextStyle(
              fontSize: size * 0.45, fontWeight: FontWeight.bold, color: Colors.black87)),
    );
  }

  Widget _bubble(LiveComment comment) {
    final maxWidth = MediaQuery.sizeOf(context).width * 0.75;
    final nameColor = comment.isHost ? AppColors.gold : _colorFor(comment.userId);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(6, 5, 12, 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.38),
            borderRadius: BorderRadius.circular(18),
            border: comment.isHost
                ? Border.all(color: AppColors.gold.withValues(alpha: 0.8))
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _avatar(comment),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(comment.username,
                              textDirection: titleDirectionOf(comment.username),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: nameColor,
                                  shadows: _textShadow)),
                        ),
                        if (comment.isHost) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: AppColors.gold,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text('التاجر',
                                style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(comment.content,
                        textDirection: textDirectionOf(comment.content),
                        style: const TextStyle(
                            fontSize: 14.5,
                            height: 1.3,
                            color: Colors.white,
                            shadows: _textShadow)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItem(LiveComment comment, Animation<double> animation) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return SizeTransition(
      sizeFactor: curved,
      axisAlignment: 1,
      child: FadeTransition(
        opacity: curved,
        child: SlideTransition(
          // Rises from below, the way the feed then moves.
          position: Tween<Offset>(begin: const Offset(0, 0.6), end: Offset.zero)
              .animate(curved),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: GestureDetector(
              onLongPress: () => _openActions(comment),
              child: _bubble(comment),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pinnedBar(LiveComment pinned) {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          const Icon(Icons.push_pin, size: 16, color: AppColors.gold),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: '${isolate(pinned.username)}: ',
                    style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.gold)),
                TextSpan(text: isolate(pinned.content)),
              ]),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Colors.white),
            ),
          ),
          if (widget.isModerator && widget.onUnpin != null)
            IconButton(
              icon: const Icon(Icons.close, size: 16, color: Colors.white70),
              tooltip: 'إلغاء التثبيت',
              visualDensity: VisualDensity.compact,
              onPressed: widget.onUnpin,
            ),
        ],
      ),
    );
  }

  Widget _quickRepliesRow() {
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: widget.quickReplies.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final text = widget.quickReplies[i];
          return ActionChip(
            label: Text(text, style: const TextStyle(color: Colors.white, fontSize: 13)),
            backgroundColor: Colors.black.withValues(alpha: 0.4),
            side: const BorderSide(color: Colors.white24),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            visualDensity: VisualDensity.compact,
            onPressed: () => _submit(text),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final height = (MediaQuery.sizeOf(context).height * 0.30).clamp(170.0, 300.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.pinned != null) _pinnedBar(widget.pinned!),
        SizedBox(
          height: height,
          child: Stack(
            children: [
              ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.white],
                  stops: [0.0, 0.35],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: AnimatedList(
                  key: _listKey,
                  controller: _scrollController,
                  reverse: true,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  initialItemCount: _displayed.length,
                  itemBuilder: (context, index, animation) {
                    if (index < 0 || index >= _displayed.length) {
                      return const SizedBox.shrink();
                    }
                    return _buildItem(_displayed[index], animation);
                  },
                ),
              ),
              if (_unseen > 0)
                Positioned(
                  bottom: 6,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: ActionChip(
                      avatar: const Icon(Icons.arrow_downward, size: 16),
                      label: Text('$_unseen تعليقات جديدة'),
                      onPressed: _jumpToNewest,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (widget.canComment && widget.quickReplies.isNotEmpty) ...[
          const SizedBox(height: 4),
          _quickRepliesRow(),
        ],
        // الشريط يظهر إن كان هناك ما يُعرض فيه: حقل تعليق أو زرّ مشاركة.
        if (widget.canComment || widget.onShare != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                if (widget.canComment)
                  IconButton(
                    icon: const Icon(Icons.send, color: Colors.white),
                    onPressed: _submit,
                  ),
                if (widget.canComment)
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      textAlign: TextAlign.right,
                      maxLength: 300,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'اكتب تعليقاً...',
                        counterText: '',
                        hintStyle: const TextStyle(color: Colors.white54),
                        filled: true,
                        fillColor: Colors.black.withValues(alpha: 0.35),
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                if (!widget.canComment) const Spacer(),
                if (widget.onShare != null)
                  IconButton(
                    icon: const Icon(Icons.share, color: Colors.white),
                    tooltip: 'مشاركة البث',
                    onPressed: widget.onShare,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
