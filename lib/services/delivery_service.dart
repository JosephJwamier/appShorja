import 'dart:convert';
import '../models/delivery_order.dart';
import 'analytics_service.dart';
import 'api_client.dart';

/// Calls the delivery hand-off endpoints — the platform does not manage the
/// delivery company's drivers, it only hands a leg off and later reacts to
/// the buyer confirming or refusing receipt. See core.views.DeliveryOrderViewSet
/// and ReservationViewSet.send_to_delivery on the backend.
class DeliveryService {
  final _client = ApiClient.instance;

  // accessToken is kept for call-site compatibility — ApiClient tracks the
  // live token itself (and silently refreshes it on a 401).

  /// Seller sends a paid reservation off to the delivery company, instead of
  /// cancelling it. The buyer's other paid orders from the same store to the
  /// same address leave with it — one trip, one fee — unless the seller split
  /// them off (see core.views.send_with_siblings). [sentCount] says how many
  /// left, and [message] says it in the seller's words.
  Future<({DeliveryOrder order, String message, int sentCount, int trips})>
      sendToDelivery({
    required String accessToken,
    required int reservationId,
  }) async {
    final response =
        await _client.post('/reservations/$reservationId/send-to-delivery/');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200 || response.statusCode == 201) {
      return (
        order: DeliveryOrder.fromJson(data['data'] as Map<String, dynamic>),
        message: data['message'] as String? ?? 'تم إسناد التوصيل لشركة التوصيل',
        // An older server sends one order at a time and says nothing.
        sentCount: data['sent_count'] as int? ?? 1,
        trips: data['trips'] as int? ?? 1,
      );
    }
    throw Exception(data['message'] ?? 'فشل إسناد الطلب لشركة التوصيل');
  }

  /// البائع يفصل طلباً عن بقية طلبات المشتري نفسه ليخرج وحده
  /// ([separately] = true)، أو يعيده إليها (false).
  Future<String> shipSeparately({
    required int reservationId,
    required bool separately,
  }) async {
    final response = await _client.post(
      '/reservations/$reservationId/ship-separately/',
      body: {'separately': separately},
    );
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200) {
      return data['message'] as String? ??
          (separately ? 'سيخرج هذا المنتج وحده' : 'عاد المنتج إلى الطلب المدموج');
    }
    throw Exception(data['message'] ??
        (separately ? 'تعذّر فصل الطلب' : 'تعذّرت إعادة الدمج'));
  }

  /// البائع يسجّل أنه سلّم الطلب للمشتري يداً بيد: لا يلغيه المشتري وحده
  /// بعدها، ويُحوَّل المبلغ بعد مدة الضمان إن لم يُفتح نزاع.
  Future<String> handOver({required int reservationId}) async {
    final response =
        await _client.post('/reservations/$reservationId/hand-over/');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200) {
      return data['message'] as String? ?? 'سُجّل التسليم';
    }
    throw Exception(data['message'] ?? 'تعذّر تسجيل التسليم');
  }

  /// طلب من الخارج: البائع شحنه من بلد المصدر. يُرسل مرة ثانية لتصحيح رقم
  /// التتبع ما لم يصل العراق.
  Future<String> markAbroadShipped({
    required int reservationId,
    required String trackingNumber,
    String? carrier,
  }) async {
    final response = await _client.post(
      '/reservations/$reservationId/abroad-shipped/',
      body: {
        'tracking_number': trackingNumber,
        if (carrier != null && carrier.trim().isNotEmpty) 'carrier': carrier,
      },
    );
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200) {
      return data['message'] as String? ?? 'سُجّل الشحن';
    }
    throw Exception(data['message'] ?? 'تعذّر تسجيل الشحن');
  }

  /// طلب من الخارج: وصل نقطة الاستلام في العراق.
  Future<String> markAbroadArrived({required int reservationId}) async {
    final response =
        await _client.post('/reservations/$reservationId/abroad-arrived/');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200) {
      return data['message'] as String? ?? 'سُجّل الوصول';
    }
    throw Exception(data['message'] ?? 'تعذّر تسجيل الوصول');
  }

  /// البائع استعاد قطعة طلبٍ أُلغي بعد تسليمه يداً بيد، فتعود إلى المخزون.
  Future<String> markGoodsReturned({required int reservationId}) async {
    final response =
        await _client.post('/reservations/$reservationId/goods-returned/');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode == 200) {
      return data['message'] as String? ?? 'أُعيدت القطعة إلى المخزون';
    }
    throw Exception(data['message'] ?? 'تعذّر إعادة القطعة إلى المخزون');
  }

  /// Buyer presses "received" once the item has physically arrived. This
  /// only confirms physical receipt — it does NOT release the held payment.
  /// The payment is released automatically once the item's warranty period
  /// passes with no dispute, or earlier if the buyer explicitly approves via
  /// ReservationService.approveAndReleasePayment. Returns the backend's
  /// message, which already reflects the item's actual warranty length.
  Future<String> confirmReceipt({
    required String accessToken,
    required int deliveryOrderId,
  }) async {
    final response =
        await _client.post('/delivery-orders/$deliveryOrderId/confirm-receipt/');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw Exception(data['message'] ?? 'فشل تأكيد الاستلام');
    }
    AppAnalytics.deliveryConfirmed(deliveryOrderId: deliveryOrderId.toString());
    return data['message'] as String? ?? 'تم تأكيد الاستلام';
  }

  /// Buyer refuses the item at the door. With a `reason`, this opens a
  /// support-reviewed dispute (full refund is the admin's call); with no
  /// reason it's a plain refusal — the deposit (+ delivery fee if paid in
  /// full) is forfeited once the company confirms it collected the item
  /// back, and only the rest is refunded. Returns the backend's message,
  /// which already reflects which of the two this was.
  Future<String> refuseReceipt({
    required String accessToken,
    required int deliveryOrderId,
    String reason = '',
  }) async {
    final response = await _client.post(
      '/delivery-orders/$deliveryOrderId/refuse-receipt/',
      body: {'reason': reason},
    );
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200 && response.statusCode != 204) {
      throw Exception(data['message'] ?? 'فشل رفض الاستلام');
    }
    return data['message'] as String? ?? 'تم رفض الاستلام';
  }
}
