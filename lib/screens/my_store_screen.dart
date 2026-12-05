import 'package:flutter/material.dart';
import 'package:marketplace_app/widgets/app_network_image.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import '../config/deep_link_config.dart';
import '../models/auction.dart';
import '../models/representative_request.dart';
import '../models/store.dart';
import '../providers/auth_provider.dart';
import '../providers/ledger_provider.dart';
import '../providers/store_provider.dart';
import '../providers/my_items_provider.dart';
import '../providers/representative_requests_provider.dart';
import '../services/auction_service.dart';
import '../services/item_service.dart';
import '../utils/bidi.dart';
import '../utils/formatters.dart';
import '../utils/share_helper.dart';
import '../theme/app_colors.dart';
import '../widgets/store/owner_item_sheet.dart';
import 'ledger/dashboard_tab.dart';
import 'add_item_screen.dart';
import 'auction_details_screen.dart';
import 'create_store_screen.dart';
import 'edit_auction_screen.dart';
import 'edit_store_screen.dart';
import 'manage_coupons_screen.dart';
import 'product_details_screen.dart';
import 'store_profile_screen.dart';
import '../widgets/store/store_badges.dart';
import '../utils/error_text.dart';

class MyStoreScreen extends StatefulWidget {
  const MyStoreScreen({super.key});

  @override
  State<MyStoreScreen> createState() => _MyStoreScreenState();
}

class _MyStoreScreenState extends State<MyStoreScreen> {
  // المزادات هنا لا داخل تبويبها: السحب للتحديث يجلبها مع الباقي، ورقمها
  // يظهر على التبويب قبل فتحه.
  final _auctionService = AuctionService();
  List<Auction> _auctions = [];
  bool _auctionsLoading = true;
  String? _auctionsError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    // All providers resolved up front — the screen may be popped while
    // loadMyStore is in flight, after which `context` is unusable.
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final provider = Provider.of<StoreProvider>(context, listen: false);
    final myItems = Provider.of<MyItemsProvider>(context, listen: false);
    final representatives =
        Provider.of<RepresentativeRequestsProvider>(context, listen: false);
    final ledger = Provider.of<LedgerProvider>(context, listen: false);
    final token = auth.accessToken;
    if (token == null) return;
    await provider.loadMyStore(accessToken: token);
    if (provider.myStore == null) return;

    // الباقي معاً لا واحداً بعد الآخر: كل تبويب يمتلئ حين يصله جوابه.
    await Future.wait([
      if (auth.user != null)
        myItems.loadMyItems(accessToken: token, ownerId: auth.user!.id),
      representatives.loadActiveRepresentatives(accessToken: token),
      _loadAuctions(),
      ledger.loadDashboard(),
      ledger.loadContacts(),
    ]);
  }

  Future<void> _loadAuctions() async {
    final token = context.read<AuthProvider>().accessToken;
    if (token == null) return;
    setState(() {
      _auctionsLoading = _auctions.isEmpty;
      _auctionsError = null;
    });
    try {
      final list = await _auctionService.fetchMyAuctions(accessToken: token);
      if (!mounted) return;
      setState(() {
        _auctions = list;
        _auctionsLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _auctionsError = errorText(e);
        _auctionsLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // التطبيق كله عربي (locale في MaterialApp)، فهذا تأكيد لا أكثر، مثل
    // بقية الشاشات.
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: Consumer<StoreProvider>(
          builder: (context, provider, _) {
            if (provider.isLoading && provider.myStore == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (provider.errorMessage != null && provider.myStore == null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline,
                          size: 50, color: AppColors.error),
                      const SizedBox(height: 12),
                      Text(provider.errorMessage!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: _load,
                        child: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (provider.myStore == null) {
              return SafeArea(child: _CreateStorePrompt(onRefresh: _load));
            }
            return _StoreView(
              store: provider.myStore!,
              dateFormatter: formatDateAr,
              onRefresh: _load,
              auctions: _AuctionsData(
                items: _auctions,
                loading: _auctionsLoading,
                error: _auctionsError,
                reload: _loadAuctions,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// مزادات المتجر كما جلبتها الشاشة، مع ما يعيد جلبها.
class _AuctionsData {
  final List<Auction> items;
  final bool loading;
  final String? error;
  final Future<void> Function() reload;
  const _AuctionsData({
    required this.items,
    required this.loading,
    required this.error,
    required this.reload,
  });

  int get liveCount => items.where((a) => a.isActive).length;
}

class _CreateStorePrompt extends StatelessWidget {
  final Future<void> Function() onRefresh;
  const _CreateStorePrompt({required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.storefront_outlined,
                size: 100, color: AppColors.outline),
            const SizedBox(height: 16),
            const Text(
              'ليس لديك متجر بعد',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: AppColors.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'أنشئ متجرك لتصبح هويتك التجاريّة الرسميّة. كلّ منتجاتك سترتبط به.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.onSurfaceVariant, fontSize: 14),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: () async {
                final result = await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const CreateStoreScreen(),
                  ),
                );
                if (result == true) {
                  onRefresh();
                }
              },
              icon: const Icon(Icons.add_business),
              label: const Text('أنشئ متجري الآن'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryContainer,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// العرض الرئيسيّ — رأس قابل للطيّ + تبويبات أربعة
class _StoreView extends StatelessWidget {
  final Store store;
  final String Function(DateTime) dateFormatter;
  final Future<void> Function() onRefresh;
  final _AuctionsData auctions;
  const _StoreView({
    required this.store,
    required this.dateFormatter,
    required this.onRefresh,
    required this.auctions,
  });

  @override
  Widget build(BuildContext context) {
    final productCount = context.select<MyItemsProvider, int>(
        (p) => p.items.length);
    return DefaultTabController(
      length: 4,
      child: RefreshIndicator(
        onRefresh: onRefresh,
        // السحب يصل من قائمة التبويب نفسها (عمق 1 داخل NestedScrollView)،
        // لا من الرأس وحده.
        notificationPredicate: (n) => n.depth <= 1,
        child: NestedScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(child: _CoverHeader(store: store)),
            SliverToBoxAdapter(child: _StoreInfoHeader(store: store)),
            SliverPersistentHeader(
              pinned: true,
              delegate: _TabBarDelegate(
                TabBar(
                  labelColor: AppColors.primary,
                  unselectedLabelColor: AppColors.onSurfaceVariant,
                  indicatorColor: AppColors.primary,
                  indicatorWeight: 3,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  labelStyle: const TextStyle(
                      fontSize: 14.5, fontWeight: FontWeight.bold),
                  tabs: [
                    const Tab(text: 'لوحة'),
                    _CountTab(label: 'المنتجات', count: productCount),
                    _CountTab(
                      label: 'المزادات',
                      count: auctions.liveCount > 0
                          ? auctions.liveCount
                          : auctions.items.length,
                      live: auctions.liveCount > 0,
                    ),
                    const Tab(text: 'عن المتجر'),
                  ],
                ),
              ),
            ),
          ],
          body: TabBarView(
            children: [
              const StoreDashboardTab(),
              const _ProductsTab(),
              _AuctionsTab(data: auctions),
              _AboutTab(store: store, dateFormatter: dateFormatter),
            ],
          ),
        ),
      ),
    );
  }
}

/// تبويب برقم صغير: عدد المنتجات، أو عدد المزادات المباشرة بالذهبي.
class _CountTab extends StatelessWidget {
  final String label;
  final int count;
  final bool live;
  const _CountTab({required this.label, required this.count, this.live = false});

  @override
  Widget build(BuildContext context) {
    return Tab(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label, overflow: TextOverflow.fade, softWrap: false)),
          if (count > 0) ...[
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: live
                    ? const Color(0xFFF7C948)
                    : AppColors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.onSurface),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _confirmToggleActive(BuildContext context, Store store) async {
  if (store.suspendedByAdmin) {
    await showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('أوقفت الإدارة متجرك'),
        content: const Text(
            'لا يظهر متجرك ولا منتجاتك للزبائن الآن. تواصل مع الدعم لمعرفة السبب وإعادة فتحه.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('حسناً'),
          ),
        ],
      ),
    );
    return;
  }
  final activating = !store.isActive;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(activating ? 'تفعيل المتجر' : 'إيقاف المتجر'),
      content: Text(
        activating
            ? 'سيصبح متجرك ومنتجاتك مرئية للجميع من جديد.'
            : 'سيتوقف ظهور متجرك ومنتجاته للزوار مؤقتًا، ويمكنك تفعيله من جديد في أي وقت.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('تراجع'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(activating ? 'تفعيل' : 'إيقاف'),
        ),
      ],
    ),
  );
  if (confirm != true || !context.mounted) return;

  final auth = context.read<AuthProvider>();
  final storeProvider = context.read<StoreProvider>();
  final messenger = ScaffoldMessenger.of(context);
  final result = await storeProvider.toggleActive(
    accessToken: auth.accessToken!,
    storeId: store.id,
    isActive: activating,
  );
  if (!result.success) {
    messenger.showSnackBar(
      SnackBar(content: Text(result.message), backgroundColor: AppColors.error),
    );
  }
}

// رأس المعلومات: الاسم + الحالة + زر التعديل + الإحصاءات
class _StoreInfoHeader extends StatelessWidget {
  final Store store;
  const _StoreInfoHeader({required this.store});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 56, 16, 0),
          child: Column(
            children: [
              Text(
                store.name,
                textDirection: titleDirectionOf(store.name),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: AppColors.onSurface,
                ),
              ),
              if (store.badges.isNotEmpty) ...[
                const SizedBox(height: 8),
                StoreBadgesRow(kinds: store.badges, size: 26),
              ],
              const SizedBox(height: 8),
              Builder(builder: (context) {
                final Color chip = store.suspendedByAdmin
                    ? AppColors.error
                    : (store.isActive
                        ? AppColors.primary
                        : AppColors.onSurfaceVariant);
                final label = store.suspendedByAdmin
                    ? 'أوقفته الإدارة'
                    : (store.isActive ? 'متجر نشط' : 'متوقّف');
                return InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _confirmToggleActive(context, store),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: chip.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          store.suspendedByAdmin
                              ? Icons.block
                              : (store.isActive
                                  ? Icons.toggle_on
                                  : Icons.toggle_off_outlined),
                          size: 18,
                          color: chip,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          label,
                          style: TextStyle(
                            color: chip,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      final auth = context.read<AuthProvider>();
                      final storeProvider = context.read<StoreProvider>();
                      final navigator = Navigator.of(context);
                      final result = await navigator.push<bool>(
                        MaterialPageRoute(
                          builder: (_) => EditStoreScreen(store: store),
                        ),
                      );
                      if (result == true) {
                        await storeProvider.loadMyStore(
                            accessToken: auth.accessToken!);
                      }
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text(
                      'تعديل المتجر',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryContainer,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 52,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              ManageCouponsScreen(storeId: store.id),
                        ),
                      );
                    },
                    icon: const Icon(Icons.confirmation_number_outlined,
                        size: 18),
                    label: const Text(
                      'الكوبونات',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: _StatColumn(
                    value: '${store.totalItems}', label: 'منتج'),
              ),
              _statDivider(),
              Expanded(
                child: _StatColumn(
                    value: '${store.totalActiveItems}', label: 'نشط'),
              ),
              _statDivider(),
              Expanded(
                child: _StatColumn(
                    value: '${store.createdAt.year}', label: 'انضمام'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _statDivider() {
    return Container(
      width: 1,
      height: 36,
      color: AppColors.outlineVariant.withValues(alpha: 0.4),
    );
  }
}

// تبويب المنتجات — منتجاتي الأصليّة + المنتجات التي أُمثّلها كمندوب
class _ProductsTab extends StatefulWidget {
  const _ProductsTab();

  @override
  State<_ProductsTab> createState() => _ProductsTabState();
}

class _ProductsTabState extends State<_ProductsTab>
    with AutomaticKeepAliveClientMixin {
  int? _openingItemId;
  OwnerItemState? _filter;
  String _query = '';
  final _searchController = TextEditingController();

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openRepresentedItem(RepresentativeRequest r) async {
    if (_openingItemId != null) return;
    final auth = context.read<AuthProvider>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _openingItemId = r.item.id);
    try {
      final listing = await ItemService().fetchListingByItemId(
        accessToken: auth.accessToken!,
        itemId: r.item.id,
      );
      if (!mounted) return;
      if (listing == null) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('لا يوجد عرض سعر ثابت لهذا المنتج بعد'),
            backgroundColor: AppColors.error,
          ),
        );
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ProductDetailsScreen(
            listing: listing,
            representativeAssignmentId: r.id,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(errorText(e)),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingItemId = null);
    }
  }

  Future<void> _addProduct() async {
    final auth = context.read<AuthProvider>();
    final myItems = context.read<MyItemsProvider>();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AddItemScreen()),
    );
    if (auth.accessToken != null && auth.user != null) {
      await myItems.loadMyItems(
          accessToken: auth.accessToken!, ownerId: auth.user!.id);
    }
  }

  SliverGridDelegate get _grid =>
      const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 0.66,
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final currentUserId = context.watch<AuthProvider>().user?.id;
    return Consumer2<MyItemsProvider, RepresentativeRequestsProvider>(
      builder: (context, myItems, reps, _) {
        if (myItems.isLoading && myItems.items.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final represented = reps.active
            .where((r) =>
                r.representative.id == currentUserId && r.canList)
            .toList();

        if (myItems.items.isEmpty && represented.isEmpty) {
          return _EmptyState(
            icon: Icons.inventory_2_outlined,
            message: myItems.errorMessage ?? 'لا توجد منتجات في متجرك بعد',
            actionLabel: 'أضف منتجاً',
            onAction: _addProduct,
          );
        }

        final shown = filterOwnerProducts(myItems.items, _filter, _query);
        final counts = countOwnerProducts(myItems.items);
        final searching = _filter != null || _query.trim().isNotEmpty;

        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    Expanded(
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
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 44,
                      child: FilledButton.icon(
                        onPressed: _addProduct,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('أضف'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.primaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  children: [
                    for (final f in kOwnerProductFilters) ...[
                      ChoiceChip(
                        label: Text(
                            '${f.$2} ${counts[f.$3] ?? 0}'),
                        selected: _filter == f.$3,
                        onSelected: (_) => setState(() => _filter = f.$3),
                        visualDensity: VisualDensity.compact,
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
            if (myItems.items.isNotEmpty) ...[
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'منتجاتي'),
              ),
              if (shown.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text('لا منتجات تطابق هذا',
                          style: TextStyle(color: AppColors.onSurfaceVariant)),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  sliver: SliverGrid(
                    gridDelegate: _grid,
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final item = shown[index];
                        return _StoreProductCard(
                          title: item.title,
                          quantity: item.quantity,
                          price: item.price,
                          imageUrl: item.firstImage,
                          status: ownerStatusInfo(item),
                          onTap: () => showOwnerItemSheet(context, item),
                        );
                      },
                      childCount: shown.length,
                    ),
                  ),
                ),
            ],
            // المندوب: لا تدخل في فلاتر منتجاتي، وتختفي حين يبحث البائع.
            if (represented.isNotEmpty && !searching) ...[
              const SliverToBoxAdapter(
                child: _SectionHeader(title: 'منتجات أُمثّلها كمندوب'),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                sliver: SliverGrid(
                  gridDelegate: _grid,
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final r = represented[index];
                      return _StoreProductCard(
                        title: r.item.title,
                        quantity: r.item.quantity,
                        price: r.item.price,
                        imageUrl: r.item.firstImage,
                        status: ownerStatusInfo(r.item),
                        repBadgeLabel: 'مندوب',
                        isLoading: _openingItemId == r.item.id,
                        onTap: () => _openRepresentedItem(r),
                      );
                    },
                    childCount: represented.length,
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 40)),
          ],
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppColors.onSurface,
          ),
        ),
      ),
    );
  }
}

// تبويب المزادات
class _AuctionsTab extends StatefulWidget {
  final _AuctionsData data;
  const _AuctionsTab({required this.data});

  @override
  State<_AuctionsTab> createState() => _AuctionsTabState();
}

class _AuctionsTabState extends State<_AuctionsTab>
    with AutomaticKeepAliveClientMixin {
  Timer? _ticker;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // العدّاد يدقّ ما دام بين المزادات مباشر أو قادم فقط.
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final running =
          widget.data.items.any((a) => a.isActive || a.isUpcoming);
      if (mounted && running) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _cancel(Auction auction) async {
    final auth = context.read<AuthProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إلغاء المزاد'),
        content: Text(
            'يُلغى مزاد «${isolate(auction.item.title)}» ويعود المنتج مسوّدة. يمكنك طرحه من جديد لاحقاً.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('تراجع')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('ألغِ المزاد'),
          ),
        ],
      ),
    );
    if (sure != true || auth.accessToken == null) return;
    final result = await AuctionService()
        .cancelAuction(accessToken: auth.accessToken!, auctionId: auction.id);
    messenger.showSnackBar(SnackBar(
      content: Text(result.message),
      backgroundColor: result.success ? AppColors.success : AppColors.error,
    ));
    if (result.success) await widget.data.reload();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final data = widget.data;
    if (data.loading) return const Center(child: CircularProgressIndicator());
    if (data.error != null && data.items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: AppColors.error),
              const SizedBox(height: 12),
              Text(data.error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: data.reload,
                child: const Text('إعادة المحاولة'),
              ),
            ],
          ),
        ),
      );
    }
    if (data.items.isEmpty) {
      return const _EmptyState(
        icon: Icons.gavel_outlined,
        message: 'لا توجد مزادات في متجرك بعد',
      );
    }
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: data.items.length,
      itemBuilder: (context, i) => _StoreAuctionCard(
        auction: data.items[i],
        onEdited: data.reload,
        onCancel: () => _cancel(data.items[i]),
      ),
    );
  }
}

// تبويب عن المتجر — حقول Store الحقيقيّة
class _AboutTab extends StatelessWidget {
  final Store store;
  final String Function(DateTime) dateFormatter;
  const _AboutTab({required this.store, required this.dateFormatter});

  Future<void> _launchPhone(String phone) async {
    final uri = Uri.parse('tel:$phone');
    if (await canLaunchUrl(uri)) await launchUrl(uri);
  }

  Future<void> _launchWhatsapp(String phone) async {
    final uri = Uri.parse('https://wa.me/${toWhatsappDigits(phone)}');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final divider = Divider(
      height: 24,
      color: AppColors.outlineVariant.withValues(alpha: 0.4),
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        if (store.description.isNotEmpty) ...[
          const Text(
            'وصف المتجر',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: AppColors.onSurface,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            store.description,
            textDirection: textDirectionOf(store.description),
            style: const TextStyle(
              fontSize: 15,
              height: 1.7,
              color: AppColors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
        ],
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: AppColors.outlineVariant.withValues(alpha: 0.3),
            ),
          ),
          child: Column(
            children: [
              _InfoRow(
                icon: Icons.person_outline,
                label: 'المالك',
                value: store.user.username,
              ),
              divider,
              _InfoRow(
                icon: Icons.calendar_today_outlined,
                label: 'تاريخ الإنشاء',
                value: dateFormatter(store.createdAt),
              ),
              divider,
              _InfoRow(
                icon: Icons.inventory_2_outlined,
                label: 'إجمالي المنتجات',
                value: '${store.totalItems}',
              ),
              if (store.defaultLocation != null &&
                  store.defaultLocation!.isNotEmpty) ...[
                divider,
                _InfoRow(
                  icon: Icons.location_on_outlined,
                  label: 'الموقع',
                  value: store.defaultLocation!,
                ),
              ],
              if (store.phoneNumber.isNotEmpty) ...[
                divider,
                _InfoRow(
                  icon: Icons.phone_outlined,
                  label: 'رقم الهاتف',
                  value: store.phoneNumber,
                  ltrValue: true,
                  onTap: () => _launchPhone(store.phoneNumber),
                ),
              ],
              if (store.whatsappNumber.isNotEmpty) ...[
                divider,
                _InfoRow(
                  icon: Icons.chat_outlined,
                  label: 'واتساب',
                  value: store.whatsappNumber,
                  ltrValue: true,
                  onTap: () => _launchWhatsapp(store.whatsappNumber),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// بطاقة مزاد في متجري
class _StoreAuctionCard extends StatelessWidget {
  final Auction auction;
  final Future<void> Function() onEdited;
  final VoidCallback onCancel;
  const _StoreAuctionCard({
    required this.auction,
    required this.onEdited,
    required this.onCancel,
  });

  bool get _canEdit =>
      auction.bidCount == 0 && !auction.isEnded && !auction.isCancelled;

  /// انتهى أو أُلغي ولم يزايد أحد: يُطرح من جديد على الصف نفسه.
  bool get _canRelist =>
      auction.bidCount == 0 &&
      auction.winner == null &&
      (auction.isCancelled || auction.status == 'ended' ||
          (auction.status == 'active' && auction.isEnded));

  Future<void> _openEditor(BuildContext context, {bool relist = false}) async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => EditAuctionScreen(auction: auction, relist: relist),
      ),
    );
    if (result == true) await onEdited();
  }

  static const _gold = Color(0xFFF7C948);

  String _formatRemaining() {
    final now = DateTime.now();
    int secs;
    if (auction.isUpcoming) {
      secs = auction.startTime.difference(now).inSeconds;
      if (secs <= 0) return 'يبدأ الآن';
    } else if (auction.isActive) {
      secs = auction.endTime.difference(now).inSeconds;
      if (secs <= 0) return 'انتهى';
    } else {
      return 'انتهى';
    }
    final d = secs ~/ 86400;
    final h = (secs % 86400) ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    final s = secs % 60;
    if (d > 0) return '$d يوم $h س';
    if (h > 0) return '${h.toString().padLeft(2,'0')}:${m.toString().padLeft(2,'0')}:${s.toString().padLeft(2,'0')}';
    return '${m.toString().padLeft(2,'0')}:${s.toString().padLeft(2,'0')}';
  }

  @override
  Widget build(BuildContext context) {
    final Color badgeColor;
    final String badgeLabel;
    if (auction.isCancelled) {
      badgeColor = AppColors.errorContainer;
      badgeLabel = 'ملغى';
    } else if (auction.isActive) {
      badgeColor = _gold;
      badgeLabel = 'مباشر';
    } else if (auction.isUpcoming) {
      badgeColor = AppColors.secondary;
      badgeLabel = 'قادم';
    } else {
      badgeColor = AppColors.onSurfaceVariant;
      badgeLabel = 'منتهي';
    }

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AuctionDetailsScreen(auction: auction),
        ),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.outlineVariant.withValues(alpha: 0.25),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            // صورة المنتج
            ClipRRect(
              borderRadius: const BorderRadius.horizontal(right: Radius.circular(16)),
              child: Stack(
                children: [
                  SizedBox(
                    width: 100,
                    height: 100,
                    child: auction.item.firstImage != null
                        ? AppNetworkImage(
                            auction.item.firstImage!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: AppColors.surfaceContainer,
                              child: const Icon(Icons.broken_image,
                                  color: AppColors.onSurfaceVariant),
                            ),
                          )
                        : Container(
                            color: AppColors.surfaceContainer,
                            child: const Icon(Icons.gavel,
                                color: AppColors.onSurfaceVariant),
                          ),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: badgeColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        badgeLabel,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppColors.onSurface,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // التفاصيل
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                // الشاشة صارت من اليمين: «البداية» هي اليمين. كانت البطاقة
                // تُبنى على «النهاية» ونصّ مُحاذى يميناً لتبدو عربية في شاشة
                // من اليسار، والترتيب داخل الصفوف معكوس للسبب نفسه.
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            auction.item.title,
                            textDirection: titleDirectionOf(auction.item.title),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.onSurface,
                            ),
                          ),
                        ),
                        if (_canEdit)
                          InkWell(
                            onTap: () => _openEditor(context),
                            borderRadius: BorderRadius.circular(20),
                            child: const Padding(
                              padding: EdgeInsets.all(4),
                              child: Icon(Icons.edit_outlined,
                                  size: 16, color: AppColors.secondary),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text(
                          formatNum(auction.currentPrice),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'IQD',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.groups,
                                size: 14,
                                color: AppColors.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Text(
                              '${auction.bidCount} مزايد',
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        if (!auction.isEnded) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: auction.isActive
                                  ? AppColors.primary.withValues(alpha: 0.1)
                                  : AppColors.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.timer_outlined,
                                  size: 12,
                                  color: auction.isActive
                                      ? AppColors.primary
                                      : AppColors.onSurfaceVariant,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  _formatRemaining(),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: auction.isActive
                                        ? AppColors.primary
                                        : AppColors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (_canEdit || _canRelist)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Wrap(
                          spacing: 4,
                          children: [
                            if (_canEdit)
                              TextButton(
                                onPressed: onCancel,
                                style: TextButton.styleFrom(
                                  foregroundColor: AppColors.error,
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: const Text('ألغِ المزاد'),
                              ),
                            if (_canRelist)
                              TextButton.icon(
                                onPressed: () =>
                                    _openEditor(context, relist: true),
                                icon: const Icon(Icons.replay, size: 16),
                                label: const Text('أعد طرحه'),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _EmptyState({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: AppColors.outline),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.onSurfaceVariant),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.add),
              label: Text(actionLabel!),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryContainer,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// شريط التبويبات الملتصق
class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  final TabBar tabBar;
  _TabBarDelegate(this.tabBar);

  @override
  double get minExtent => tabBar.preferredSize.height;
  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(color: AppColors.surface, child: tabBar);
  }

  @override
  bool shouldRebuild(_TabBarDelegate oldDelegate) =>
      oldDelegate.tabBar != tabBar;
}

// الغلاف الداكن + الشعار المتراكب
class _CoverHeader extends StatelessWidget {
  final Store store;
  const _CoverHeader({required this.store});

  @override
  Widget build(BuildContext context) {
    final cover = store.fullCoverUrl;
    // الغلاف يبدأ من أعلى الشاشة تحت شريط الحالة، وطوله يزيد بقدره، فتبقى
    // الأزرار في أعلاه على كل هاتف وبينها وبين الشعار المسافة نفسها.
    //
    // كان ارتفاعه ثابتاً (180) ومُوسَّطاً في صندوق 220: فيبدأ على بعد 20
    // من أعلى الشاشة بشريط فاتح فوقه، ثم يُضاف ارتفاع شريط الحالة فوق
    // ذلك — فتنزل الأزرار إلى وسط الغلاف ملاصقة للشعار.
    final topInset = MediaQuery.paddingOf(context).top;
    final coverHeight = 150 + topInset;
    return SizedBox(
      height: coverHeight + 40,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          ClipRect(
            child: SizedBox(
              height: coverHeight,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  cover != null
                      ? AppNetworkImage(
                          cover,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _gradientBg(),
                        )
                      : _gradientBg(),
                  // مثل صفحة المتجر عند الزبون: الرجوع في اليمين، والمعاينة
                  // والمشاركة في اليسار (الشاشة كلها من اليمين الآن).
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(12, topInset + 8, 12, 0),
                      child: Row(
                        children: [
                          _circleIcon(
                            context,
                            Icons.arrow_back_ios_new,
                            () => Navigator.maybePop(context),
                            tooltip: 'رجوع',
                          ),
                          const Spacer(),
                          _circleIcon(
                            context,
                            Icons.visibility_outlined,
                            () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    StoreProfileScreen(store: store),
                              ),
                            ),
                            tooltip: 'اعرض متجرك كما يراه الزبون',
                          ),
                          const SizedBox(width: 8),
                          _circleIcon(
                            context,
                            Icons.share,
                            () => _share(context),
                            tooltip: 'شارك متجرك',
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            child: Container(
              width: 110,
              height: 110,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.surfaceContainerLowest,
                border: Border.all(
                  color: AppColors.surfaceContainerLowest,
                  width: 5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipOval(
                child: store.fullLogoUrl != null
                    ? AppNetworkImage(
                        store.fullLogoUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _logoFallback(),
                      )
                    : _logoFallback(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _logoFallback() {
    return Container(
      color: AppColors.surfaceContainer,
      child: const Icon(Icons.storefront,
          size: 48, color: AppColors.onSurfaceVariant),
    );
  }

  /// متجر متوقف: من يفتح الرابط لا يرى شيئاً، فيُسأل البائع أولاً.
  Future<void> _share(BuildContext context) async {
    if (!store.isActive || store.suspendedByAdmin) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('متجرك متوقف'),
          content: const Text(
              'من يفتح الرابط الآن لن يرى متجرك ولا منتجاتك. شاركه على أي حال؟'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('تراجع')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('شارك')),
          ],
        ),
      );
      if (go != true || !context.mounted) return;
    }
    await shareLink(
      context,
      text: DeepLinkConfig.storeLink(store.id),
      subject: store.name,
    );
  }

  Widget _gradientBg() {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.secondary, AppColors.onSurface],
        ),
      ),
    );
  }

  Widget _circleIcon(
      BuildContext context, IconData icon, VoidCallback onTap,
      {required String tooltip}) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppColors.surface.withValues(alpha: 0.9),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            // 10 + 20 + 10 = 40: أصغر زر يُضغط بالإبهام دون أن يُخطئ.
            padding: const EdgeInsets.all(10),
            child: Icon(icon, size: 20, color: AppColors.onSurface),
          ),
        ),
      ),
    );
  }
}

class _StatColumn extends StatelessWidget {
  final String value;
  final String label;
  const _StatColumn({required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: AppColors.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            color: AppColors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  /// رقم هاتف: يُكتب من اليسار وإلا قُلب «+964» إلى آخره. التاريخ والموقع
  /// عربيان، وكتابتهما من اليسار كانت تقلب «4 ديسمبر 2026» إلى «2026 ديسمبر 4».
  final bool ltrValue;
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
    this.ltrValue = false,
  });

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        Icon(icon, size: 18, color: AppColors.onSurfaceVariant),
        const SizedBox(width: 8),
        Text('$label:',
            style: const TextStyle(
                color: AppColors.onSurfaceVariant, fontSize: 14)),
        const SizedBox(width: 6),
        // القيمة في نهاية السطر (يساره) مقابل التسمية في بدايته.
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.left,
            textDirection:
                ltrValue ? TextDirection.ltr : textDirectionOf(value),
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 14,
              color: onTap != null ? AppColors.primary : AppColors.onSurface,
            ),
          ),
        ),
      ],
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

// بطاقة منتج بنظام "الشورجة"
class _StoreProductCard extends StatelessWidget {
  final String title;
  final int quantity;
  final double? price;
  final String? imageUrl;
  final ({Color color, String label}) status;
  final String? repBadgeLabel;
  final bool isLoading;
  final VoidCallback? onTap;
  const _StoreProductCard({
    required this.title,
    required this.quantity,
    this.price,
    required this.imageUrl,
    required this.status,
    this.repBadgeLabel,
    this.isLoading = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: isLoading ? null : onTap,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppColors.outlineVariant.withValues(alpha: 0.25),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(16)),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: imageUrl != null
                        ? AppNetworkImage(
                            imageUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: AppColors.surfaceContainer,
                              child: const Icon(Icons.broken_image,
                                  color: AppColors.onSurfaceVariant),
                            ),
                          )
                        : Container(
                            color: AppColors.surfaceContainer,
                            child: const Icon(Icons.image,
                                color: AppColors.onSurfaceVariant),
                          ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: status.color,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      status.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                if (repBadgeLabel != null)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.secondary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        repBadgeLabel!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                if (isLoading)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withValues(alpha: 0.25),
                      child: const Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    textDirection: titleDirectionOf(title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: AppColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (price != null)
                    Text(
                      formatIqd(price!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.primary,
                      ),
                    ),
                  Text(
                    'الكمية: $quantity',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}