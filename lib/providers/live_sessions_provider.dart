import 'package:flutter/material.dart';
import '../models/live_session.dart';
import '../services/live_session_service.dart';
import '../utils/error_text.dart';

class LiveSessionsProvider extends ChangeNotifier {
  LiveSessionsProvider({LiveSessionService? service})
      : _service = service ?? LiveSessionService();

  final LiveSessionService _service;

  List<LiveSession> _sessions = [];
  bool _isLoading = false;
  bool _isLoadingMore = false;
  String? _errorMessage;
  int _currentPage = 1;
  bool _hasMore = false;
  String _ordering = '-current_viewer_count';

  List<LiveSession> get sessions => _sessions;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  String? get errorMessage => _errorMessage;
  bool get hasMore => _hasMore;
  String get ordering => _ordering;

  String? _status = 'live';

  /// يزيد مع كل [loadSessions]: ضغطتان سريعتان على «الأكثر مشاهدة» ثم
  /// «الأحدث» ترسلان طلبين، وقد يصل الأول آخراً. ردّ الطلب القديم يُهمَل
  /// فيبقى الترتيب المعروض مطابقاً للزر المختار.
  int _gen = 0;
  DateTime? _moreFailedAt;

  Future<void> loadSessions({
    required String accessToken,
    String? ordering,
    String? status = 'live',
  }) async {
    final gen = ++_gen;
    _isLoading = true;
    _isLoadingMore = false;
    _errorMessage = null;
    _currentPage = 1;
    _status = status;
    _moreFailedAt = null;
    if (ordering != null) _ordering = ordering;
    notifyListeners();

    try {
      final result = await _service.fetchLiveSessions(
        accessToken: accessToken,
        ordering: _ordering,
        status: status,
        page: 1,
      );
      if (gen != _gen) return;
      _sessions = result.sessions;
      _hasMore = result.hasMore;
    } catch (e) {
      if (gen != _gen) return;
      _errorMessage = errorText(e);
    } finally {
      if (gen == _gen) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// الصفحة التالية، تُطلب من الشاشة عند الاقتراب من آخر الشبكة.
  Future<void> loadMore({required String accessToken}) async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    // بعد فشل لا نعيد مع كل حركة تمرير؛ ننتظر قليلاً.
    final failedAt = _moreFailedAt;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < const Duration(seconds: 5)) {
      return;
    }
    final gen = _gen;
    _isLoadingMore = true;
    notifyListeners();

    try {
      final result = await _service.fetchLiveSessions(
        accessToken: accessToken,
        ordering: _ordering,
        status: _status,
        page: _currentPage + 1,
      );
      if (gen != _gen) return;
      _currentPage++;
      // بثّ انتقل بين الصفحتين أثناء التمرير لا يظهر مرتين.
      final seen = {for (final s in _sessions) s.id};
      _sessions = [
        ..._sessions,
        ...result.sessions.where((s) => !seen.contains(s.id)),
      ];
      _hasMore = result.hasMore;
      _moreFailedAt = null;
    } catch (_) {
      // الظاهر يبقى؛ المحاولة التالية بعد مهلة قصيرة.
      if (gen == _gen) _moreFailedAt = DateTime.now();
    } finally {
      if (gen == _gen) {
        _isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  /// Optimistic local toggle so the discovery grid's like button feels
  /// instant; the actual REST call happens from the viewer/card widget.
  void applyLikeUpdate(int sessionId, bool isLiked, int likesCount) {
    final index = _sessions.indexWhere((s) => s.id == sessionId);
    if (index == -1) return;
    _sessions[index] = _sessions[index].copyWith(
      isLikedByMe: isLiked,
      likesCount: likesCount,
    );
    notifyListeners();
  }
}
