import '../models/reservation.dart';

/// الطلبات التي تخرج برحلة توصيل واحدة تُعرض بطاقةً واحدة.
///
/// الخادم وحده يقرّر من يركب مع من (Reservation.mergeKey: المشتري نفسه،
/// البائع نفسه، العنوان نفسه، مكان الاستلام نفسه، ولم يخرج أيٌّ منها بعد).
/// هنا تُجمع فقط: كل مجموعة تأخذ مكان أحدث طلب فيها، فلا تقفز القائمة،
/// والطلب الذي فصله البائع يبقى بطاقة وحده.
///
/// يُرجع قائمة مجموعات بترتيب العرض؛ مجموعة من طلب واحد = بطاقة عادية.
List<List<Reservation>> mergeForDelivery(List<Reservation> list) {
  final groups = <List<Reservation>>[];
  final byKey = <String, List<Reservation>>{};
  for (final r in list) {
    final key = r.mergeKey;
    if (key == null || r.shipSeparately) {
      groups.add([r]);
      continue;
    }
    final group = byKey[key];
    if (group != null) {
      group.add(r);
    } else {
      final fresh = [r];
      byKey[key] = fresh;
      groups.add(fresh);
    }
  }
  return groups;
}

/// ما يخرج مع [r] حين يُرسل للتوصيل، من غيره — كما سيفعل الخادم.
List<Reservation> mergeSiblings(Reservation r, List<Reservation> all) {
  final key = r.mergeKey;
  if (key == null || r.shipSeparately) return const [];
  return all
      .where((o) => o.id != r.id && o.mergeKey == key && !o.shipSeparately)
      .toList();
}

/// طلب فصله البائع وما زال له رفاق ينتظرون الرحلة نفسها: يُعرض عليه
/// «إعادة الدمج».
bool canRejoin(Reservation r, List<Reservation> all) {
  final key = r.mergeKey;
  if (key == null || !r.shipSeparately) return false;
  return all.any((o) => o.id != r.id && o.mergeKey == key);
}
