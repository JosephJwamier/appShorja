import 'package:flutter/material.dart';
import 'package:marketplace_app/widgets/app_network_image.dart';
import 'package:provider/provider.dart';
import '../models/product.dart';
import '../providers/auth_provider.dart';
import '../providers/my_items_provider.dart';
import '../theme/app_colors.dart';
import '../utils/formatters.dart';
import '../widgets/store/owner_item_sheet.dart';
import 'add_item_screen.dart';
import '../utils/bidi.dart';

/// كل منتجات البائع في قائمة واحدة. الضغط على منتج يفتح ورقة الإجراءات
/// نفسها التي في «متجري»: كانت لهذه الشاشة أزرارها الخاصة، فاختلفت عن
/// المتجر (تحذف المحجوز، لا تعيد المتوقف للعرض، تعدّل سعر المباع).
class MyItemsScreen extends StatefulWidget {
  const MyItemsScreen({super.key});

  @override
  State<MyItemsScreen> createState() => _MyItemsScreenState();
}

class _MyItemsScreenState extends State<MyItemsScreen> {
  OwnerItemState? _filter;
  String _query = '';
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final auth = context.read<AuthProvider>();
    final myItems = context.read<MyItemsProvider>();
    final token = auth.accessToken;
    final user = auth.user;
    if (token == null || user == null) return;
    await myItems.loadMyItems(accessToken: token, ownerId: user.id);
  }

  Future<void> _addProduct() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AddItemScreen()),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('منتجاتي'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios),
            tooltip: 'رجوع',
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'أضف منتجاً',
              onPressed: _addProduct,
            ),
          ],
        ),
        body: Consumer<MyItemsProvider>(
          builder: (context, myItems, _) {
            final items = myItems.items;
            // المؤشر الكامل لأول تحميل فقط. بعده تبقى القائمة ويظهر خط رفيع
            // فوقها: كان كل تعديل أو حذف يمسحها ويعيدها إلى أعلاها.
            if (myItems.isLoading && items.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (items.isEmpty) {
              return RefreshIndicator(
                onRefresh: _load,
                child: _EmptyView(
                  error: myItems.errorMessage,
                  onRetry: _load,
                  onAdd: _addProduct,
                ),
              );
            }

            final shown = filterOwnerProducts(items, _filter, _query);
            final counts = countOwnerProducts(items);
            return RefreshIndicator(
              onRefresh: _load,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 2,
                      child: myItems.isLoading
                          ? const LinearProgressIndicator(minHeight: 2)
                          : null,
                    ),
                  ),
                  if (myItems.errorMessage != null)
                    SliverToBoxAdapter(
                      child: _ErrorStrip(
                        message: myItems.errorMessage!,
                        onRetry: _load,
                      ),
                    ),
                  SliverToBoxAdapter(child: _searchField()),
                  SliverToBoxAdapter(child: _filterChips(counts)),
                  if (shown.isEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: Text(
                            'لا منتجات تطابق هذا',
                            style: TextStyle(color: AppColors.onSurfaceVariant),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, index) {
                        final item = shown[index];
                        return _MyItemTile(
                          item: item,
                          onTap: () => showOwnerItemSheet(context, item),
                        );
                      },
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: SizedBox(
        height: 44,
        child: TextField(
          controller: _searchController,
          onChanged: (v) => setState(() => _query = v),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'ابحث في منتجاتك',
            prefixIcon: const Icon(Icons.search, size: 20),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    tooltip: 'امسح البحث',
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  ),
            contentPadding: EdgeInsets.zero,
            filled: true,
            fillColor: AppColors.surfaceContainerLow,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(22),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterChips(Map<OwnerItemState?, int> counts) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        children: [
          for (final f in kOwnerProductFilters) ...[
            ChoiceChip(
              label: Text('${f.$2} ${counts[f.$3] ?? 0}'),
              selected: _filter == f.$3,
              onSelected: (_) => setState(() => _filter = f.$3),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }
}

/// سطر واحد يقول للبائع ما ينقص المنتج أو ما يفعله به، أو null.
String? ownerItemHint(Product p) {
  switch (ownerStateOf(p)) {
    case OwnerItemState.draft:
      return p.listingType == 'auction'
          ? 'انتهى مزاده بلا بيع'
          : 'لم يُنشر بعد — اضغط لتنشره للبيع';
    case OwnerItemState.paused:
      return 'مخفيّ عن الزبائن — اضغط لتعيده للعرض';
    case OwnerItemState.reserved:
      return 'عليه طلب لم يكتمل';
    case OwnerItemState.sold:
      return p.status == 'sold' && p.quantity <= 0
          ? 'نفدت الكمية — زدها ليعود للعرض'
          : null;
    case OwnerItemState.active:
      return null;
  }
}

class _MyItemTile extends StatelessWidget {
  final Product item;
  final VoidCallback onTap;
  const _MyItemTile({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final status = ownerStatusInfo(item);
    final hint = ownerItemHint(item);
    final placeholder = Container(
      color: AppColors.surfaceContainer,
      child: const Icon(Icons.image, color: AppColors.onSurfaceVariant),
    );

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: item.firstImage != null
                      ? AppNetworkImage(
                          item.firstImage!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => placeholder,
                        )
                      : placeholder,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      textDirection: titleDirectionOf(item.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: status.color.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            status.label,
                            style: TextStyle(
                              color: status.color,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (item.price != null)
                          Text(
                            formatIqd(item.price!),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                        Text(
                          'الكمية: ${item.quantity}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    if (hint != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        hint,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.more_vert, color: AppColors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// لا منتجات: إما لم يضف البائع شيئاً، أو فشل أول تحميل. قابلة للسحب
/// للتحديث، وفيها ما يفعله بعدها.
class _EmptyView extends StatelessWidget {
  final String? error;
  final Future<void> Function() onRetry;
  final Future<void> Function() onAdd;
  const _EmptyView({
    required this.error,
    required this.onRetry,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final failed = error != null;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(32, 96, 32, 32),
      children: [
        Icon(
          failed ? Icons.error_outline : Icons.inventory_2_outlined,
          size: 56,
          color: failed ? AppColors.error : AppColors.onSurfaceVariant,
        ),
        const SizedBox(height: 12),
        Text(
          failed ? error! : 'لم تضف أي منتج بعد',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15),
        ),
        const SizedBox(height: 16),
        Center(
          child: failed
              ? OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('إعادة المحاولة'),
                )
              : FilledButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: const Text('أضف منتجاً'),
                ),
        ),
      ],
    );
  }
}

/// فشل تحديث والقائمة السابقة ما زالت معروضة: تبقى، ويُقال ذلك فوقها.
class _ErrorStrip extends StatelessWidget {
  final String message;
  final Future<void> Function() onRetry;
  const _ErrorStrip({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 18, color: AppColors.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'تعذّر التحديث: $message',
              style: const TextStyle(fontSize: 12.5, color: AppColors.error),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('أعد')),
        ],
      ),
    );
  }
}
