class StoreCoupon {
  final int id;
  final int store;
  final String storeName;
  final String code;
  final double amount;
  final double minOrderAmount;
  final String description;
  final bool isActive;
  final DateTime? expiresAt;
  final DateTime createdAt;
  final bool isCollected;

  /// كم زبوناً يجمعه؛ null = بلا حدّ.
  final int? maxUses;

  /// كم بقي ليُجمع؛ null = بلا حدّ.
  final int? remaining;

  /// كوبون مكافأة من المنصة: عدده تحدّده المنصة لا المتجر.
  final bool platformFunded;

  /// لماذا لا يستطيع المستخدم جمعه قبل أن يضغط: 'phone_unverified' أو
  /// 'exhausted'، أو null إن استطاع (أو جمعه).
  final String? collectBlocker;

  StoreCoupon({
    required this.id,
    required this.store,
    this.storeName = '',
    required this.code,
    required this.amount,
    required this.minOrderAmount,
    required this.description,
    required this.isActive,
    this.expiresAt,
    required this.createdAt,
    required this.isCollected,
    this.maxUses,
    this.remaining,
    this.platformFunded = false,
    this.collectBlocker,
  });

  static double _toDouble(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory StoreCoupon.fromJson(Map<String, dynamic> json) {
    return StoreCoupon(
      id: json['id'] as int,
      store: json['store'] as int,
      storeName: json['store_name'] as String? ?? '',
      code: json['code'] as String? ?? '',
      amount: _toDouble(json['amount']),
      minOrderAmount: _toDouble(json['min_order_amount']),
      description: json['description'] as String? ?? '',
      isActive: json['is_active'] as bool? ?? true,
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'].toString())
          : null,
      createdAt: DateTime.parse(json['created_at'] as String),
      isCollected: json['is_collected'] as bool? ?? false,
      maxUses: json['max_uses'] as int?,
      remaining: json['remaining'] as int?,
      platformFunded: json['platform_funded'] as bool? ?? false,
      collectBlocker: json['collect_blocker'] as String?,
    );
  }
}
