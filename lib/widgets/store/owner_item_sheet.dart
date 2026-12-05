import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/product.dart';
import '../../providers/auth_provider.dart';
import '../../providers/my_items_provider.dart';
import '../../providers/store_provider.dart';
import '../../screens/create_listing_screen.dart';
import '../../screens/edit_item_screen.dart';
import '../../screens/edit_listing_price_screen.dart';
import '../../screens/product_details_screen.dart';
import '../../services/item_service.dart';
import '../../theme/app_colors.dart';
import '../../utils/formatters.dart';
import '../../utils/error_text.dart';
import '../../utils/bidi.dart';

/// حالة المنتج كما يديرها صاحبه. «متوقف» مسوّدة بقي سعرها: أوقفها البائع
/// ويعيدها بضغطة، بخلاف المسوّدة التي لم تُعرض قط.
enum OwnerItemState { active, paused, draft, reserved, sold }

OwnerItemState ownerStateOf(Product p) {
  switch (p.status) {
    case 'active':
      return OwnerItemState.active;
    case 'reserved':
      return OwnerItemState.reserved;
    case 'sold':
    case 'transferred':
      return OwnerItemState.sold;
    case 'draft':
      return p.listingType == 'fixed'
          ? OwnerItemState.paused
          : OwnerItemState.draft;
    default:
      return OwnerItemState.draft;
  }
}

({Color color, String label}) ownerStatusInfo(Product p) {
  switch (ownerStateOf(p)) {
    case OwnerItemState.active:
      return (color: AppColors.primary, label: 'نشط');
    case OwnerItemState.paused:
      return (color: AppColors.tertiary, label: 'متوقف');
    case OwnerItemState.draft:
      return (color: AppColors.onSurfaceVariant, label: 'مسوّدة');
    case OwnerItemState.reserved:
      return (color: AppColors.secondary, label: 'محجوز');
    case OwnerItemState.sold:
      return (
        color: AppColors.error,
        label: p.status == 'transferred' ? 'نُقل' : 'مباع',
      );
  }
}

/// فلاتر قائمة منتجات البائع: المفتاح، والتسمية، وما يدخل فيه. تشترك فيها
/// «متجري» و«منتجاتي» فلا تختلف الشاشتان فيما تعدّه «متوقفاً» مثلاً.
const kOwnerProductFilters = <(String, String, OwnerItemState?)>[
  ('all', 'الكل', null),
  ('active', 'نشط', OwnerItemState.active),
  ('paused', 'متوقف', OwnerItemState.paused),
  ('draft', 'مسوّدة', OwnerItemState.draft),
  ('reserved', 'محجوز', OwnerItemState.reserved),
  ('sold', 'مباع', OwnerItemState.sold),
];

/// منتجات تبقى في القائمة بعد الفلتر والبحث. منفصلة ليُختبر منطقها وحده.
List<Product> filterOwnerProducts(
    List<Product> items, OwnerItemState? state, String query) {
  final q = query.trim().toLowerCase();
  return items.where((p) {
    if (state != null && ownerStateOf(p) != state) return false;
    if (q.isEmpty) return true;
    return p.title.toLowerCase().contains(q) ||
        (p.nameAr ?? '').toLowerCase().contains(q);
  }).toList();
}

/// كم منتجاً في كل فلتر، بمرور واحد على القائمة.
Map<OwnerItemState?, int> countOwnerProducts(List<Product> items) {
  final counts = <OwnerItemState?, int>{null: items.length};
  for (final p in items) {
    final s = ownerStateOf(p);
    counts[s] = (counts[s] ?? 0) + 1;
  }
  return counts;
}

/// يفتح ورقة الإجراءات لمنتج من رقمه (من اللوحة: «نفد: ...»، «الأكثر مبيعاً»).
Future<void> openOwnerItemById(BuildContext context, int itemId) async {
  final myItems = context.read<MyItemsProvider>();
  final auth = context.read<AuthProvider>();
  final messenger = ScaffoldMessenger.of(context);
  Product? find() =>
      myItems.items.where((p) => p.id == itemId).firstOrNull;
  var product = find();
  if (product == null && auth.accessToken != null && auth.user != null) {
    await myItems.loadMyItems(
        accessToken: auth.accessToken!, ownerId: auth.user!.id);
    product = find();
  }
  if (!context.mounted) return;
  if (product == null) {
    messenger.showSnackBar(const SnackBar(
      content: Text('لم يعد هذا المنتج في متجرك'),
      backgroundColor: AppColors.error,
    ));
    return;
  }
  await showOwnerItemSheet(context, product);
}

/// كل ما يفعله البائع بمنتجه من متجره: يراه كما يراه الزبون، يعدّله، يغيّر
/// سعره، يوقفه أو يعيده، ينشر المسوّدة، أو يحذفه.
Future<void> showOwnerItemSheet(BuildContext context, Product product) async {
  final action = await showModalBottomSheet<_OwnerAction>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(child: _OwnerItemSheet(product: product)),
    ),
  );
  if (action == null || !context.mounted) return;
  await _run(context, product, action);
}

enum _OwnerAction { preview, edit, price, pause, resume, publish, delete }

Future<void> _run(
    BuildContext context, Product product, _OwnerAction action) async {
  final auth = context.read<AuthProvider>();
  final myItems = context.read<MyItemsProvider>();
  final stores = context.read<StoreProvider>();
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final service = ItemService();

  Future<void> reload() async {
    final token = auth.accessToken;
    final user = auth.user;
    if (token == null || user == null) return;
    await Future.wait([
      myItems.loadMyItems(accessToken: token, ownerId: user.id),
      stores.loadMyStore(accessToken: token),
    ]);
  }

  // شاشتا التعديل والنشر تحدّثان قائمة المنتجات بنفسهما قبل أن تُغلقا
  // (تُفتحان من أماكن أخرى أيضاً)؛ يبقى عدّاد المتجر وحده.
  Future<void> refreshStore() async {
    final token = auth.accessToken;
    if (token != null) await stores.loadMyStore(accessToken: token);
  }

  void say(String text, {bool ok = true}) => messenger.showSnackBar(SnackBar(
        content: Text(text),
        backgroundColor: ok ? AppColors.success : AppColors.error,
      ));

  switch (action) {
    case _OwnerAction.preview:
      try {
        final listing = await service.fetchListingByItemId(
            accessToken: auth.accessToken!, itemId: product.id);
        if (listing == null) {
          say('لا يوجد عرض سعر لهذا المنتج بعد', ok: false);
          return;
        }
        await navigator.push(MaterialPageRoute(
            builder: (_) => ProductDetailsScreen(listing: listing)));
      } catch (e) {
        say(errorText(e), ok: false);
      }
    case _OwnerAction.edit:
      final saved = await navigator.push<bool>(MaterialPageRoute(
          builder: (_) => EditItemScreen(product: product)));
      if (saved == true) await refreshStore();
    case _OwnerAction.price:
      final changed = await navigator.push<bool>(MaterialPageRoute(
          builder: (_) => EditListingPriceScreen(product: product)));
      if (changed == true) await reload();
    case _OwnerAction.publish:
      final published = await navigator.push<bool>(MaterialPageRoute(
          builder: (_) => CreateListingScreen(
              itemId: product.id, itemTitle: product.title)));
      if (published == true) await refreshStore();
    case _OwnerAction.pause:
    case _OwnerAction.resume:
      final result = await service.setPaused(
          itemId: product.id, paused: action == _OwnerAction.pause);
      say(result.message, ok: result.success);
      if (result.success) await reload();
    case _OwnerAction.delete:
      if (!context.mounted) return;
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('حذف منتج'),
          content: Text('هل تريد حذف «${isolate(product.title)}»؟ لا يمكن التراجع.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('تراجع')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              child: const Text('احذف'),
            ),
          ],
        ),
      );
      if (sure != true) return;
      try {
        await service.deleteItem(
            accessToken: auth.accessToken!, itemId: product.id);
        say('حُذف «${isolate(product.title)}»');
        await reload();
      } catch (e) {
        say(errorText(e), ok: false);
      }
  }
}

class _OwnerItemSheet extends StatelessWidget {
  final Product product;
  const _OwnerItemSheet({required this.product});

  @override
  Widget build(BuildContext context) {
    final state = ownerStateOf(product);
    final status = ownerStatusInfo(product);
    final fixed = product.listingType == 'fixed';
    final isAuctionDraft =
        state == OwnerItemState.draft && product.listingType == 'auction';

    Widget tile(IconData icon, String label, _OwnerAction action,
            {Color? color, String? subtitle}) =>
        ListTile(
          leading: Icon(icon, color: color ?? AppColors.primary),
          title: Text(label, style: TextStyle(color: color)),
          subtitle: subtitle == null ? null : Text(subtitle),
          onTap: () => Navigator.pop(context, action),
        );

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(product.title,
                    textDirection: titleDirectionOf(product.title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: status.color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(status.label,
                          style: TextStyle(
                              color: status.color,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ),
                    if (product.price != null)
                      Text(formatIqd(product.price!),
                          style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary)),
                    Text('الكمية: ${product.quantity}',
                        style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.onSurfaceVariant)),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (fixed)
            tile(Icons.visibility_outlined, 'اعرضه كما يراه الزبون',
                _OwnerAction.preview),
          tile(Icons.edit_outlined, 'تعديل المنتج والكمية', _OwnerAction.edit),
          if (fixed && state != OwnerItemState.sold)
            tile(Icons.sell_outlined, 'تعديل السعر', _OwnerAction.price),
          if (state == OwnerItemState.active && fixed)
            tile(Icons.pause_circle_outline, 'أوقف العرض مؤقتاً',
                _OwnerAction.pause,
                subtitle: 'يختفي عن الزبائن ويبقى سعره'),
          if (state == OwnerItemState.paused)
            tile(Icons.play_circle_outline, 'أعده للعرض', _OwnerAction.resume),
          if (state == OwnerItemState.draft && !isAuctionDraft)
            tile(Icons.publish_outlined, 'انشره للبيع', _OwnerAction.publish),
          if (isAuctionDraft)
            const ListTile(
              leading: Icon(Icons.gavel_outlined,
                  color: AppColors.onSurfaceVariant),
              title: Text('انتهى مزاده بلا بيع'),
              subtitle: Text('أعد طرحه من تبويب المزادات'),
            ),
          if (state != OwnerItemState.reserved)
            tile(Icons.delete_outline, 'حذف المنتج', _OwnerAction.delete,
                color: AppColors.error),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
