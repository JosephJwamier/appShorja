import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/auth_provider.dart';
import '../providers/category_provider.dart';
import '../providers/home_feed_provider.dart';
import '../providers/notifications_provider.dart';
import '../providers/following_provider.dart';
import '../services/auth_service.dart';
import '../theme/app_colors.dart';
import '../utils/auth_gate.dart';
import '../utils/refreshable_tab.dart';
import '../widgets/home/home_search_bar.dart';
import '../widgets/home/categories_row.dart';
import '../widgets/home/categories_bottom_sheet.dart';
import '../widgets/home/home_product_card.dart';
import '../widgets/home/home_sections.dart';
import '../widgets/home/daily_deals_section.dart';
import '../widgets/home/following_stores_section.dart';
import '../features/location/screens/map_screen.dart';
import '../models/filter_params.dart';
import 'category_browse_screen.dart';
import 'category_products_screen.dart';
import 'deals_screen.dart';
import 'filter_screen.dart';
import 'interests_selection_screen.dart';
import 'notifications_screen.dart';
import 'recommended_listings_screen.dart';
import 'search_screen.dart';

/// الرئيسية، من الأعلى:
///   البحث ← التصنيفات (أقسامه أولاً) ← بانر «قريب منك» ← مباشر الآن ←
///   شاهدتها مؤخراً ← مقترح لك ← صفقات اليوم ← جديد من متاجرك ←
///   مزادات تنتهي قريباً ← في محافظتك ← اكتشف المزيد (كل المنتجات).
/// كل قسم يختفي حين يكون فارغاً. «اكتشف المزيد» يحوي كل منتج مرة، وما
/// ظهر في قسم فوقه يأتي في آخره لا في أوله.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> implements RefreshableTab {
  static const _lastVisitKey = 'home_last_visit_ms';

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  /// الزيارة السابقة لهذه: ما نشرته المتاجر المتابَعة بعدها «جديد».
  DateTime? _lastVisit;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialize());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final previous = prefs.getInt(_lastVisitKey);
      if (previous != null && mounted) {
        setState(() =>
            _lastVisit = DateTime.fromMillisecondsSinceEpoch(previous));
      }
      await prefs.setInt(_lastVisitKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
    if (!mounted) return;
    await _onRefresh();
  }

  void _onScroll() {
    if (!mounted) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 400) {
      context
          .read<HomeFeedProvider>()
          .loadMore(token: context.read<AuthProvider>().browseToken);
    }
  }

  @override
  Future<void> refreshTab() => _onRefresh();

  /// يجلب كل شيء ثم يبدّل: الصفحة لا تفرغ ولا تقفز أثناء الانتظار.
  Future<void> _onRefresh() async {
    final auth = context.read<AuthProvider>();
    final token = auth.browseToken;
    await Future.wait([
      context.read<CategoryProvider>().loadCategories(accessToken: token),
      context
          .read<HomeFeedProvider>()
          .load(token: token, signedIn: auth.isLoggedIn),
      context.read<FollowingProvider>().load(accessToken: token),
    ]);
  }

  void _onCategorySelected(int? categoryId) {
    if (categoryId == null) return;
    // الضغط على تصنيف يفتح شاشة تصفّح مستقلة: الرئيسية لا تُفلتر.
    final categories = context.read<CategoryProvider>().categories;
    final matches = categories.where((c) => c.id == categoryId);
    final category = matches.isNotEmpty ? matches.first : null;

    if (category != null && !category.isRoot) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CategoryProductsScreen(
            categoryId: category.id,
            title: category.displayName,
          ),
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CategoryBrowseScreen(initialCategoryId: categoryId),
      ),
    );
  }

  void _onSearch(String query) {
    if (query.trim().isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(initialQuery: query.trim()),
      ),
    );
  }

  /// الفلتر يفتح نتائجه في البحث، فلا تتغيّر أقسام الرئيسية خلسة.
  Future<void> _openFilterScreen() async {
    final token = context.read<AuthProvider>().browseToken;
    final navigator = Navigator.of(context);
    final result = await navigator.push<FilterParams>(
      MaterialPageRoute(
        builder: (_) => FilterScreen(
            initialFilters: FilterParams.empty, accessToken: token),
      ),
    );
    if (result == null || !result.hasActiveFilters) return;
    navigator.push(MaterialPageRoute(
      builder: (_) => SearchScreen(initialFilters: result),
    ));
  }

  Future<void> _pickInterests() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const InterestsSelectionScreen()),
    );
    if (mounted) await _onRefresh();
  }

  Future<void> _signUp() async {
    if (await requireAuth(context, reason: 'لتصلك اقتراحات تناسبك') &&
        mounted) {
      await _onRefresh();
    }
  }

  bool _savingGender = false;

  /// من بطاقة الرئيسية: يُحفظ ثم تُعاد الصفحة مرتّبة له (الخادم يمسح
  /// ترتيبه المخزّن حين يتغيّر).
  Future<void> _saveGender(String gender) async {
    final auth = context.read<AuthProvider>();
    final token = auth.accessToken;
    if (token == null || _savingGender) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _savingGender = true);
    final result =
        await AuthService().updateProfile(accessToken: token, gender: gender);
    if (!mounted) return;
    setState(() => _savingGender = false);
    if (!result.success) {
      messenger.showSnackBar(SnackBar(content: Text(result.message)));
      return;
    }
    await auth.updateUser(result.user!);
    if (mounted) await _onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = context.select<AuthProvider, bool>((a) => a.isLoggedIn);
    final needsGender = context.select<AuthProvider, bool>(
        (a) => a.isLoggedIn && a.user != null && a.user!.gender.isEmpty);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.surface,
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: _onRefresh,
            color: AppColors.primary,
            child: Consumer<HomeFeedProvider>(
              builder: (context, feed, _) => CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _buildAppBar()),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: HomeSearchBar(
                          controller: _searchController,
                          onSubmit: _onSearch,
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(child: _buildCategories(feed)),

                  SliverToBoxAdapter(
                    child: NearMeBanner(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const MapScreen()),
                      ),
                    ),
                  ),

                  // سؤال واحد في المرة: الجنس أولاً (يرتّب الصفحة من الآن)،
                  // ثم الاهتمامات في الزيارة التالية إن بقيت مجهولة.
                  if (!signedIn)
                    SliverToBoxAdapter(child: GuestNudge(onTap: _signUp))
                  else if (needsGender)
                    SliverToBoxAdapter(
                      child: GenderPromptCard(
                          onPick: _saveGender, saving: _savingGender),
                    )
                  else if (feed.loaded && !feed.personalized)
                    SliverToBoxAdapter(
                        child: InterestsPromptCard(onTap: _pickInterests)),

                  if (feed.live.isNotEmpty) ...[
                    const SliverToBoxAdapter(
                      child: HomeSectionHeader(
                        title: 'مباشر الآن',
                        icon: Icons.sensors,
                        iconColor: AppColors.error,
                      ),
                    ),
                    SliverToBoxAdapter(
                        child: LiveNowStrip(sessions: feed.live)),
                  ],

                  if (feed.recentlyViewed.isNotEmpty) ...[
                    const SliverToBoxAdapter(
                      child: HomeSectionHeader(
                        title: 'شاهدتها مؤخراً',
                        icon: Icons.history,
                      ),
                    ),
                    SliverToBoxAdapter(
                        child: ListingStrip(listings: feed.recentlyViewed)),
                  ],

                  if (feed.recommended.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: HomeSectionHeader(
                        title: feed.personalized ? 'مقترح لك' : 'الأكثر رواجاً',
                        icon: Icons.auto_awesome,
                        onViewAll: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) =>
                                  const RecommendedListingsScreen()),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                        child: ListingStrip(listings: feed.recommended)),
                  ],

                  if (feed.deals.isNotEmpty)
                    SliverToBoxAdapter(
                      child: DailyDealsSection(
                        listings: feed.deals,
                        onViewAll: (_) => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const DealsScreen()),
                        ),
                      ),
                    ),

                  if (signedIn)
                    SliverToBoxAdapter(
                      child: FollowingStoresSection(lastVisit: _lastVisit),
                    ),

                  if (feed.endingSoon.any((a) => a.isActive)) ...[
                    const SliverToBoxAdapter(
                      child: HomeSectionHeader(
                        title: 'مزادات تنتهي قريباً',
                        icon: Icons.gavel,
                      ),
                    ),
                    SliverToBoxAdapter(
                        child: EndingSoonStrip(auctions: feed.endingSoon)),
                  ],

                  if (feed.nearMe.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: HomeSectionHeader(
                        title: 'في محافظتك',
                        icon: Icons.location_on_outlined,
                        onViewAll: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => const MapScreen()),
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                        child: ListingStrip(listings: feed.nearMe)),
                  ],

                  const SliverToBoxAdapter(
                    child: HomeSectionHeader(title: 'اكتشف المزيد'),
                  ),
                  ..._buildDiscover(feed),
                  const SliverToBoxAdapter(child: SizedBox(height: 100)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategories(HomeFeedProvider feed) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Consumer<CategoryProvider>(
        builder: (ctx, catProv, _) {
          if (catProv.isLoading && catProv.categories.isEmpty) {
            return const SizedBox(
              height: 90,
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          // الرئيسية فقط، وما فيه منتجات؛ أقسام المستخدم أولاً.
          final roots = orderByInterest(
            catProv.categories
                .where((c) => c.isRoot && c.hasProducts != false)
                .toList(),
            (c) => c.id,
            feed.topCategoryIds,
          );
          if (roots.isEmpty) return const SizedBox.shrink();
          return CategoriesRow(
            categories: roots,
            selectedCategoryId: null,
            onCategorySelected: _onCategorySelected,
            onShowAll: () => CategoriesBottomSheet.show(
              ctx,
              categories: roots,
              selectedCategoryId: null,
              onSelect: _onCategorySelected,
            ),
          );
        },
      ),
    );
  }

  List<Widget> _buildDiscover(HomeFeedProvider feed) {
    if (feed.loadingFirst && feed.discover.isEmpty) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 60),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ];
    }
    if (feed.error != null && feed.discover.isEmpty) {
      return [SliverToBoxAdapter(child: _buildError(feed.error!))];
    }
    if (feed.discover.isEmpty && !feed.loadingMore && feed.moreError == null) {
      // منتجات المستخدم نفسه لا تُعرض له هنا: من يبيع وحده في المنصة يرى
      // الشبكة فارغة، فيُقال له لماذا بدل «لا منتجات».
      final signedIn = context.read<AuthProvider>().isLoggedIn;
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
            child: Center(
              child: Text(
                  signedIn
                      ? 'لا منتجات من بائعين آخرين بعد — منتجاتك تجدها في متجرك'
                      : 'لا منتجات بعد',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.onSurfaceVariant)),
            ),
          ),
        ),
      ];
    }
    final cardWidth = (MediaQuery.sizeOf(context).width - 16 * 2 - 12) / 2;
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverGrid(
          delegate: SliverChildBuilderDelegate(
            (ctx, i) => HomeProductCard(listing: feed.discover[i]),
            childCount: feed.discover.length,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            // ارتفاع البطاقة = عرض الصورة المربّعة + مساحة ثابتة للنص.
            mainAxisExtent: cardWidth + 150,
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: feed.loadingMore
                ? const CircularProgressIndicator()
                : feed.moreError != null
                    // فشل الصفحة التالية كان صامتاً: الآن يُقال ويُعاد.
                    ? TextButton.icon(
                        onPressed: () => feed.loadMore(
                            token: context.read<AuthProvider>().browseToken),
                        icon: const Icon(Icons.refresh),
                        label: const Text('تعذّر تحميل المزيد — أعد المحاولة'),
                      )
                    : const SizedBox.shrink(),
          ),
        ),
      ),
    ];
  }

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.map_rounded, color: AppColors.primary),
            tooltip: 'الخريطة',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MapScreen()),
            ),
          ),
          const Spacer(),
          const Text(
            'الشورجة',
            style: TextStyle(
              color: AppColors.primary,
              fontSize: 26,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.tune_rounded, color: AppColors.primary),
            tooltip: 'التصفية',
            onPressed: _openFilterScreen,
          ),
          Consumer<NotificationsProvider>(
            builder: (ctx, notif, _) => Badge(
              isLabelVisible: notif.unreadCount > 0,
              label: Text('${notif.unreadCount}'),
              backgroundColor: AppColors.primary,
              textColor: Colors.white,
              child: IconButton(
                icon: const Icon(
                  Icons.notifications_outlined,
                  color: AppColors.primary,
                ),
                onPressed: () async {
                  // تُعلَّم مقروءة بعد أن يراها، لا قبل أن تُفتح الشاشة.
                  await Navigator.push(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => const NotificationsScreen(),
                    ),
                  );
                  notif.markAllRead();
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.wifi_off_rounded,
              size: 48,
              color: AppColors.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: _onRefresh,
              child: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }
}
