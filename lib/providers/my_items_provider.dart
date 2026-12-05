import 'package:flutter/material.dart';
import '../models/product.dart';
import '../services/item_service.dart';
import '../utils/error_text.dart';

class MyItemsProvider extends ChangeNotifier {
  final ItemService _itemService = ItemService();

  List<Product> _items = [];
  bool _isLoading = false;
  String? _errorMessage;

  /// رقم آخر تحميل بدأ. «منتجاتي» و«متجري» والبيع السريع وشاشة التعديل
  /// كلها تطلب التحميل، وقد يتداخل طلبان: ما يصل من طلب أقدم لا يكتب فوق
  /// الأحدث، ولا يُطفئ مؤشر التحميل وطلب أحدث ما زال جارياً.
  int _generation = 0;

  /// يُمسح عند الخروج: ما كان لهذا الحساب لا يبقى على الشاشة لمن
  /// يمسك الهاتف بعده (AuthGate._onAuthChanged). ويُبطل تحميلاً جارياً،
  /// وإلا رجعت منتجات الحساب السابق بعد الخروج بلحظة.
  void clearForSignOut() {
    _generation++;
    _items = [];
    _errorMessage = null;
    _isLoading = false;
    notifyListeners();
  }

  List<Product> get items => _items;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  Future<void> loadMyItems({
    required String accessToken,
    required int ownerId,
  }) async {
    final generation = ++_generation;
    // أول تحميل: تظهر الصفحة الأولى فور وصولها ثم تكتمل. التحديث يُبقي
    // القائمة الحالية حتى تصل كلها، فلا تنكمش إلى مئة ثم تطول من جديد.
    final firstLoad = _items.isEmpty;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final items = await _itemService.fetchMyItems(
        accessToken: accessToken,
        ownerId: ownerId,
        onPage: firstLoad
            ? (soFar) {
                if (generation != _generation) return;
                _items = soFar;
                notifyListeners();
              }
            : null,
      );
      if (generation != _generation) return;
      _items = items;
    } catch (e) {
      if (generation != _generation) return;
      _errorMessage = errorText(e);
    } finally {
      if (generation == _generation) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }
}
