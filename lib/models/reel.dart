/// Lightweight ref to the store that posted a reel — mirrors LiveStoreRef
/// (lib/models/live_session.dart), which itself mirrors the backend's
/// PublicUserStoreSerializer shape (NOT the full Store model).
class ReelStoreRef {
  final int id;
  final String name;
  final String? logoUrl;
  final String ownerUsername;

  ReelStoreRef({
    required this.id,
    required this.name,
    this.logoUrl,
    required this.ownerUsername,
  });

  factory ReelStoreRef.fromJson(Map<String, dynamic> json) {
    return ReelStoreRef(
      id: json['id'] as int? ?? 0,
      name: json['name'] as String? ?? '',
      logoUrl: json['logo_url'] as String?,
      ownerUsername: json['owner_username'] as String? ?? '',
    );
  }
}

/// Minimal summary of the single product a reel can tag (shoppable video) —
/// just enough to render a tappable chip in the overlay; the full listing
/// (price/deposit/etc.) is fetched separately via ItemService when the chip
/// is tapped, same as any other product-details navigation in the app.
class ReelItemRef {
  final int id;
  final String title;
  final String? imageUrl;
  final double? price;

  /// لا كمية متبقية (أو لم يعد معروضاً — يراه صاحب المتجر وحده عندها).
  final bool soldOut;

  ReelItemRef({
    required this.id,
    required this.title,
    this.imageUrl,
    this.price,
    this.soldOut = false,
  });

  factory ReelItemRef.fromJson(Map<String, dynamic> json) {
    return ReelItemRef(
      id: json['id'] as int,
      title: (json['title'] ?? json['name']) as String? ?? '',
      imageUrl: (json['image'] ?? json['image_url']) as String?,
      price: json['price'] != null ? _toDouble(json['price']) : null,
      soldOut: json['sold_out'] as bool? ?? false,
    );
  }
}

class ReelTopComment {
  final String username;
  final String content;
  final bool isStoreOwner;

  const ReelTopComment({
    required this.username,
    required this.content,
    this.isStoreOwner = false,
  });

  factory ReelTopComment.fromJson(Map<String, dynamic> json) => ReelTopComment(
        username: json['username'] as String? ?? '',
        content: json['content'] as String? ?? '',
        isStoreOwner: json['is_store_owner'] as bool? ?? false,
      );
}

/// تعليق على ريل، أو ردّ على تعليق.
///
/// الردود بمستوى واحد كإنستغرام: التعليق الرئيسي يحمل [replies]، والردّ
/// يحمل [parentId] ومعه [replyToUsername] إن كان ردّاً على ردّ.
class ReelComment {
  final int id;
  final int userId;
  final String username;
  final String content;
  final DateTime createdAt;
  final int? parentId;
  final String? replyToUsername;

  /// صاحب المتجر الذي نشر الريل — يظهر بجانب اسمه وسم «البائع».
  final bool isStoreOwner;
  final List<ReelComment> replies;

  /// الإعجاب بالتعليق: الأكثر إعجاباً يصعد أعلى القائمة.
  final int likesCount;
  final bool isLikedByMe;

  /// ثبّته البائع أوّل التعليقات.
  final bool isPinned;

  ReelComment({
    required this.id,
    required this.userId,
    required this.username,
    required this.content,
    required this.createdAt,
    this.parentId,
    this.replyToUsername,
    this.isStoreOwner = false,
    this.replies = const [],
    this.likesCount = 0,
    this.isLikedByMe = false,
    this.isPinned = false,
  });

  bool get isReply => parentId != null;

  ReelComment copyWith({
    List<ReelComment>? replies,
    int? likesCount,
    bool? isLikedByMe,
    bool? isPinned,
  }) =>
      ReelComment(
        id: id,
        userId: userId,
        username: username,
        content: content,
        createdAt: createdAt,
        parentId: parentId,
        replyToUsername: replyToUsername,
        isStoreOwner: isStoreOwner,
        replies: replies ?? this.replies,
        likesCount: likesCount ?? this.likesCount,
        isLikedByMe: isLikedByMe ?? this.isLikedByMe,
        isPinned: isPinned ?? this.isPinned,
      );

  factory ReelComment.fromJson(Map<String, dynamic> json) {
    return ReelComment(
      id: json['id'] as int,
      userId: json['user_id'] as int? ?? 0,
      username: json['username'] as String? ?? '',
      content: json['content'] as String? ?? '',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
      parentId: json['parent_id'] as int?,
      replyToUsername: json['reply_to_username'] as String?,
      isStoreOwner: json['is_store_owner'] as bool? ?? false,
      likesCount: json['likes_count'] as int? ?? 0,
      isLikedByMe: json['is_liked_by_me'] as bool? ?? false,
      isPinned: json['is_pinned'] as bool? ?? false,
      replies: ((json['replies'] as List?) ?? const [])
          .map((e) => ReelComment.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class Reel {
  final int id;
  final ReelStoreRef store;
  final String caption;
  final String videoUrl;
  final String? thumbnailUrl;
  final ReelItemRef? item;
  final int durationSeconds;
  final int viewCount;
  final int likesCount;
  final int commentsCount;
  final bool isLikedByMe;
  /// محفوظ في مفضلة هذا المشاهد. خاصّ تماماً: لا عدّاد يقابله على الريل،
  /// لأن عدد من حفظوه ليس معلومةً يُراد إظهارها لصاحب المتجر.
  final bool isSavedByMe;

  /// يتابع المشاهد هذا المتجر: يختفي «➕» عن صورته.
  final bool isFollowingStore;

  /// تعليق واحد تحت الوصف («سارة: كم السعر؟»): المثبّت أو الأكثر إعجاباً.
  final ReelTopComment? topComment;
  // pending_upload / published / failed / archived — my_reels shows every
  // status, the public feed only ever returns 'published'.
  final String status;
  final DateTime createdAt;

  /// نسبة من أكملوا المشاهدة (0–100) من المشاهدات المسجّلة. تصل في «ريلزاتي»
  /// فقط، وهي null قبل أول مشاهدة مسجّلة.
  final int? completionRate;

  Reel({
    required this.id,
    required this.store,
    required this.caption,
    required this.videoUrl,
    this.thumbnailUrl,
    this.item,
    required this.durationSeconds,
    required this.viewCount,
    required this.likesCount,
    required this.commentsCount,
    required this.isLikedByMe,
    this.isSavedByMe = false,
    this.isFollowingStore = false,
    this.topComment,
    this.status = 'published',
    required this.createdAt,
    this.completionRate,
  });

  bool get isPublished => status == 'published';
  bool get hasTaggedItem => item != null;

  /// [clearItem] exists because `item: null` is indistinguishable from "not
  /// passed" in Dart's named-argument model — and removing a reel's product
  /// tag is exactly the case the edit screen needs to express.
  Reel copyWith({
    bool? isLikedByMe,
    bool? isSavedByMe,
    bool? isFollowingStore,
    int? likesCount,
    int? commentsCount,
    int? viewCount,
    String? status,
    String? caption,
    ReelItemRef? item,
    bool clearItem = false,
  }) {
    return Reel(
      id: id,
      store: store,
      caption: caption ?? this.caption,
      videoUrl: videoUrl,
      thumbnailUrl: thumbnailUrl,
      item: clearItem ? null : (item ?? this.item),
      durationSeconds: durationSeconds,
      viewCount: viewCount ?? this.viewCount,
      likesCount: likesCount ?? this.likesCount,
      commentsCount: commentsCount ?? this.commentsCount,
      isLikedByMe: isLikedByMe ?? this.isLikedByMe,
      isSavedByMe: isSavedByMe ?? this.isSavedByMe,
      isFollowingStore: isFollowingStore ?? this.isFollowingStore,
      topComment: topComment,
      status: status ?? this.status,
      createdAt: createdAt,
      completionRate: completionRate,
    );
  }

  factory Reel.fromJson(Map<String, dynamic> json) {
    final storeJson = json['store'] as Map<String, dynamic>?;
    final itemJson = json['item'] as Map<String, dynamic>?;
    return Reel(
      id: json['id'] as int,
      store: storeJson != null
          ? ReelStoreRef.fromJson(storeJson)
          : ReelStoreRef(id: 0, name: '', ownerUsername: ''),
      caption: json['caption'] as String? ?? '',
      videoUrl: json['video_url'] as String? ?? '',
      thumbnailUrl: json['thumbnail_url'] as String?,
      item: itemJson != null ? ReelItemRef.fromJson(itemJson) : null,
      durationSeconds: json['duration_seconds'] as int? ?? 0,
      viewCount: json['view_count'] as int? ?? 0,
      likesCount: json['likes_count'] as int? ?? 0,
      commentsCount: json['comments_count'] as int? ?? 0,
      isLikedByMe: json['is_liked_by_me'] as bool? ?? false,
      isSavedByMe: json['is_saved_by_me'] as bool? ?? false,
      isFollowingStore: json['is_following_store'] as bool? ?? false,
      topComment: json['top_comment'] is Map<String, dynamic>
          ? ReelTopComment.fromJson(json['top_comment'] as Map<String, dynamic>)
          : null,
      status: json['status'] as String? ?? 'published',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'] as String) ?? DateTime.now()
          : DateTime.now(),
      completionRate: (json['completion_rate'] as num?)?.round(),
    );
  }
}

double _toDouble(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0;
}
