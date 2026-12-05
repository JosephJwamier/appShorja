import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/notifications_provider.dart';
import '../providers/chats_provider.dart';
import '../providers/representative_requests_provider.dart';
import '../providers/transfers_provider.dart';
import '../providers/reservations_badge_provider.dart';
import '../theme/app_colors.dart';
import '../utils/refreshable_tab.dart';
import '../utils/visibility_aware_tab.dart';
import 'home_screen.dart';
import 'auctions_screen.dart';
import 'my_store_screen.dart';
import 'media/media_hub_screen.dart';
import 'add_item_screen.dart';
import 'my_items_screen.dart';
import 'received_requests_screen.dart';
import 'sent_requests_screen.dart';
import 'active_representatives_screen.dart';
import 'reservations_screen.dart';
import 'disputes_screen.dart';
import 'account_settings_screen.dart';
import 'my_coupons_screen.dart';
import 'favorites_screen.dart';
import 'wallet_screen.dart';
import 'chats_list_screen.dart';
import 'store_chat_screen.dart';
import 'resale_agreements_screen.dart';
import '../features/location/screens/map_screen.dart';
import '../features/location/screens/my_locations_screen.dart';
import '../utils/auth_gate.dart';
import '../utils/bidi.dart';
import '../widgets/system_nav_inset.dart';

/// مفتاح عام يتيح لأي شاشة مدفوعة فوق [MainShell] تبديل التبويب النشط
/// (مثلاً عند الضغط على شريط تنقّل مطابق ظاهر أسفل شاشة فرعية).
final GlobalKey<MainShellState> mainShellKey = GlobalKey<MainShellState>();

/// فهارس تبويبات [MainShell]. مجمّعة هنا بدل أرقام صريحة متناثرة، حتى تتم أي
/// إعادة ترتيب مستقبلية في مكان واحد ولا تنكسر [MainShellState.jumpToTab]
/// بصمت (تستدعيها الإشعارات والروابط العميقة).
abstract final class ShellTab {
  static const home = 0;
  static const auctions = 1;

  /// التبويب الموحّد: الريلز أولاً، والبث المباشر خلف مبدّل أعلى الشاشة.
  static const media = 2;

  static const chats = 3;
  static const reservations = 4;
  static const account = 5;
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => MainShellState();
}

class MainShellState extends State<MainShell> with NavStrip {
  /// تحت شريط التبويبات السفلي: لونه، فيبدوان شريطاً واحداً.
  @override
  Color get navStripColor => AppColors.surfaceContainerLowest;

  int _currentIndex = ShellTab.home;

  // مفاتيح لكل تبويب يحمّل بيانات — تُستخدم للوصول إلى State الخاص بالتبويب
  // (الذي يبقى حياً طوال الجلسة بفضل IndexedStack أدناه) واستدعاء
  // RefreshableTab.refreshTab عليه كلّما أصبح هذا التبويب هو المختار، تماماً
  // كما لو كانت شاشة مدفوعة حديثاً، إضافةً إلى إشارات VisibilityAwareTab.
  final _homeKey = GlobalKey();
  final _auctionsKey = GlobalKey();
  final _mediaKey = GlobalKey();
  final _chatsKey = GlobalKey();
  final _reservationsKey = GlobalKey();

  GlobalKey? _keyForTab(int index) => switch (index) {
        ShellTab.home => _homeKey,
        ShellTab.auctions => _auctionsKey,
        ShellTab.media => _mediaKey,
        ShellTab.chats => _chatsKey,
        ShellTab.reservations => _reservationsKey,
        _ => null,
      };

  void jumpToTab(int index) => unawaited(_selectTab(index));

  /// التبويبات التي لا معنى لها بلا هوية: المحادثات والحجوزات والحساب.
  /// الرئيسية والمزادات والريلز مفتوحة للضيوف.
  /// تبويبان يُرفض فتحهما بلا حساب: قائمتان فارغتان تمامًا للضيف، ولا
  /// شيء فيهما يستحق العرض خلف الطلب.
  ///
  /// تبويب الحساب ليس منهما: يُفتح ويعرض الطلب في متنه (_AccountTab).
  /// رفض فتحه كان يجعل الضغط عليه يبدو كعطل — زرّ لا يستجيب.
  static const _tabsNeedingAccount = {
    ShellTab.chats: 'لعرض محادثاتك',
    ShellTab.reservations: 'لعرض حجوزاتك',
  };

  Future<void> _selectTab(int index) async {
    final reason = _tabsNeedingAccount[index];
    if (reason != null && !await requireAuth(context, reason: reason)) {
      // رفض أو أغلق الورقة: يبقى حيث كان. لا ننتقل إلى تبويب فارغ ثم
      // نعتذر — الشريط السفلي يبقى مؤشِّراً على ما يراه فعلاً.
      return;
    }
    if (!mounted) return;

    if (index != _currentIndex) {
      _notifyVisibility(_currentIndex, visible: false);
    }
    setState(() => _currentIndex = index);
    _notifyVisibility(index, visible: true);
    _refreshTabAt(index);
  }

  void _refreshTabAt(int index) {
    final state = _keyForTab(index)?.currentState;
    if (state is RefreshableTab) (state as RefreshableTab).refreshTab();
  }

  /// IndexedStack يُبقي كل تبويب حياً، فالتبويب المُغادَر لا يعرف أنه اختفى.
  /// بدون هذه الإشارة يظلّ فيديو الريل يعمل — وصوته مسموعاً — خلف أي تبويب
  /// ينتقل إليه المستخدم.
  void _notifyVisibility(int index, {required bool visible}) {
    final state = _keyForTab(index)?.currentState;
    if (state is! VisibilityAwareTab) return;
    final aware = state as VisibilityAwareTab;
    if (visible) {
      aware.onTabVisible();
    } else {
      aware.onTabHidden();
    }
  }

  @override
  void initState() {
    super.initState();
    // Fire-and-forget, mirrors ChatsProvider's load-on-shell-mount pattern:
    // populates the "incoming requests" badges (representative + resale)
    // as soon as the shell appears, without waiting for the user to open
    // either screen first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthProvider>();
      final token = auth.accessToken;
      if (token == null) return;
      context
          .read<RepresentativeRequestsProvider>()
          .loadReceivedRequests(accessToken: token);
      context
          .read<TransfersProvider>()
          .loadTab(TransferTab.received, token: token);
      final userId = auth.user?.id;
      if (userId != null) {
        context
            .read<ReservationsBadgeProvider>()
            .load(accessToken: token, currentUserId: userId);
      }
    });
  }

  late final _tabs = [
    HomeScreen(key: _homeKey),
    AuctionsListView(key: _auctionsKey),
    MediaHubScreen(key: _mediaKey),
    ChatsListScreen(key: _chatsKey),
    ReservationsScreen(key: _reservationsKey),
    const _AccountTab(),
  ];

  @override
  Widget build(BuildContext context) {
    final unread = context.watch<ChatsProvider>().unreadMessagesCount;
    final pendingRequests =
        context.watch<RepresentativeRequestsProvider>().pendingReceivedCount +
        context.watch<TransfersProvider>().pendingReceivedCount;
    final reservationsNeedingAction =
        context.watch<ReservationsBadgeProvider>().pendingActionCount;

    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: _tabs),
      floatingActionButton: _currentIndex == ShellTab.home
          ? FloatingActionButton(
              heroTag: 'mainShellAddItemFab',
              backgroundColor: AppColors.primary,
              onPressed: () async {
                if (!await requireAuth(context, reason: 'لنشر منتج')) return;
                if (!context.mounted) return;
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AddItemScreen()),
                );
              },
              child: const Icon(Icons.add, color: Colors.white),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: _selectTab,
        backgroundColor: AppColors.surfaceContainerLowest,
        indicatorColor: AppColors.primaryContainer.withValues(alpha: 0.2),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home, color: AppColors.primary),
            label: 'الرئيسية',
          ),
          const NavigationDestination(
            icon: Icon(Icons.gavel_outlined),
            selectedIcon: Icon(Icons.gavel, color: AppColors.primary),
            label: 'المزادات',
          ),
          // تبويب واحد للريلز والبث المباشر معاً — التبديل بينهما من المبدّل
          // أعلى الشاشة داخل MediaHubScreen.
          const NavigationDestination(
            icon: Icon(Icons.live_tv_outlined),
            selectedIcon: Icon(Icons.live_tv, color: AppColors.primary),
            label: 'ميديا',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              backgroundColor: AppColors.primary,
              textColor: AppColors.onPrimary,
              child: const Icon(Icons.chat_bubble_outline),
            ),
            selectedIcon: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              backgroundColor: AppColors.primary,
              textColor: AppColors.onPrimary,
              child: const Icon(Icons.chat_bubble, color: AppColors.primary),
            ),
            label: 'المحادثات',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: reservationsNeedingAction > 0,
              label: Text('$reservationsNeedingAction'),
              backgroundColor: AppColors.error,
              textColor: Colors.white,
              child: const Icon(Icons.bookmark_outline),
            ),
            selectedIcon: Badge(
              isLabelVisible: reservationsNeedingAction > 0,
              label: Text('$reservationsNeedingAction'),
              backgroundColor: AppColors.error,
              textColor: Colors.white,
              child: const Icon(Icons.bookmark, color: AppColors.primary),
            ),
            label: 'حجوزاتي',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: pendingRequests > 0,
              label: Text('$pendingRequests'),
              backgroundColor: AppColors.error,
              textColor: Colors.white,
              child: const Icon(Icons.person_outline),
            ),
            selectedIcon: Badge(
              isLabelVisible: pendingRequests > 0,
              label: Text('$pendingRequests'),
              backgroundColor: AppColors.error,
              textColor: Colors.white,
              child: const Icon(Icons.person, color: AppColors.primary),
            ),
            label: 'الحساب',
          ),
        ],
      ),
    );
  }
}

// ===== تبويب الحساب =====
class _AccountTab extends StatelessWidget {
  const _AccountTab();

  @override
  Widget build(BuildContext context) {
    // watch لا read: بعد الدخول من هذه الشاشة نفسها يجب أن يختفي الطلب
    // ويظهر الحساب بلا أن يضغط المستخدم التبويب ثانية.
    final auth = context.watch<AuthProvider>();
    if (!auth.isLoggedIn) return const _GuestAccountTab();

    final repPending =
        context.watch<RepresentativeRequestsProvider>().pendingReceivedCount;
    final resalePending =
        context.watch<TransfersProvider>().pendingReceivedCount;

    // التطبيق عربي من MaterialApp (locale: ar)، وهذا الغلاف بقي من قبل ذلك.
    // سهم «التالي» هو chevron_right: ينعكس في العربية فيشير إلى اليسار.
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Stack(
              children: [
                Align(
                  alignment: Alignment.topLeft,
                  child: IconButton(
                    icon: const Icon(
                      Icons.settings_outlined,
                      color: AppColors.onSurfaceVariant,
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AccountSettingsScreen(),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.topRight,
                  // نصّ ظاهر لا tooltip: الأخير يحتاج ضغطة مطوّلة ولا
                  // يظهر باللمس العادي على الهاتف — أي أن اسم الزرّ كان
                  // مخفيّاً عن كل من يستعمل التطبيق كما يُستعمل، وتبقى
                  // أيقونة سمّاعة لا يعرف الجميع معناها.
                  child: TextButton.icon(
                    icon: const Icon(
                      Icons.support_agent_outlined,
                      size: 20,
                      color: AppColors.onSurfaceVariant,
                    ),
                    label: const Text(
                      'تواصل مع الدعم',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.onSurfaceVariant,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const StoreChatScreen(
                          isSupportChat: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Center(
              child: CircleAvatar(
                radius: 40,
                backgroundColor: AppColors.primaryContainer,
                backgroundImage: auth.user?.fullAvatarUrl != null
                    ? CachedNetworkImageProvider(auth.user!.fullAvatarUrl!)
                    : null,
                child: auth.user?.fullAvatarUrl == null
                    ? Text(
                        (auth.user?.displayName ?? '?').characters.first.toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                auth.user?.displayName ?? 'مستخدم',
                textDirection: titleDirectionOf(auth.user?.displayName ?? 'مستخدم'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 24),
            _AccountTile(
              icon: Icons.storefront_outlined,
              label: 'متجري',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MyStoreScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.inventory_2_outlined,
              label: 'منتجاتي',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MyItemsScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.gavel_outlined,
              label: 'الطلبات المرفوضة',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const DisputesScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.account_balance_wallet_outlined,
              label: 'محفظتي',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const WalletScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.confirmation_number_outlined,
              label: 'كوبوناتي',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MyCouponsScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.favorite_border_rounded,
              label: 'المفضلة',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const FavoritesScreen()),
              ),
            ),
            const Divider(height: 32),
            const Padding(
              padding: EdgeInsets.only(right: 4, bottom: 8),
              child: Text(
                'المندوبيّة',
                style: TextStyle(
                  color: AppColors.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            _AccountTile(
              icon: Icons.inbox_outlined,
              label: 'الطلبات الواردة',
              badgeCount: repPending,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ReceivedRequestsScreen(),
                ),
              ),
            ),
            _AccountTile(
              icon: Icons.outbox_outlined,
              label: 'طلباتي المرسلة',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SentRequestsScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.handshake_outlined,
              label: 'المندوبيّات النشطة',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ActiveRepresentativesScreen(),
                ),
              ),
            ),
            const Divider(height: 32),
            const Padding(
              padding: EdgeInsets.only(right: 4, bottom: 8),
              child: Text(
                'إعادة البيع',
                style: TextStyle(
                  color: AppColors.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            _AccountTile(
              icon: Icons.swap_horiz_rounded,
              label: 'اتفاقيات الإعادة',
              badgeCount: resalePending,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ResaleAgreementsScreen(),
                ),
              ),
            ),
            const Divider(height: 32),
            const Padding(
              padding: EdgeInsets.only(right: 4, bottom: 8),
              child: Text(
                'الاستكشاف',
                style: TextStyle(
                  color: AppColors.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            _AccountTile(
              icon: Icons.map_rounded,
              label: 'الخريطة التفاعلية',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MapScreen()),
              ),
            ),
            _AccountTile(
              icon: Icons.location_on_outlined,
              label: 'مواقعي',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const MyLocationsScreen()),
              ),
            ),
            const Divider(height: 32),
            _AccountTile(
              icon: Icons.logout,
              label: 'تسجيل الخروج',
              color: AppColors.error,
              onTap: () => auth.logout(
                notificationsProvider: Provider.of<NotificationsProvider>(
                  context,
                  listen: false,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final int badgeCount;

  const _AccountTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.badgeCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final hasBadge = badgeCount > 0;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: AppColors.surfaceContainerLowest,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: hasBadge
              ? AppColors.error.withValues(alpha: 0.35)
              : AppColors.surfaceContainer,
        ),
      ),
      child: ListTile(
        leading: Badge(
          isLabelVisible: hasBadge,
          label: Text('$badgeCount'),
          backgroundColor: AppColors.error,
          textColor: Colors.white,
          child: Icon(icon, color: color ?? AppColors.primary),
        ),
        title: Text(
          label,
          style: TextStyle(color: color ?? AppColors.onSurface),
        ),
        trailing: hasBadge
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.errorContainer.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badgeCount == 1 ? 'طلب جديد' : '$badgeCount طلبات جديدة',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.chevron_right,
                    color: AppColors.onSurfaceVariant,
                  ),
                ],
              )
            : const Icon(
                Icons.chevron_right,
                color: AppColors.onSurfaceVariant,
              ),
        onTap: onTap,
      ),
    );
  }
}


/// تبويب الحساب للضيف: يُفتح كأي تبويب، ويشرح لماذا لا محتوى فيه بعد.
class _GuestAccountTab extends StatelessWidget {
  const _GuestAccountTab();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: AuthPromptBody(
              title: 'حسابك في الشورجة',
              subtitle: 'سجّل الدخول لمتابعة طلباتك ومتجرك ومحفظتك، '
                  'أو أنشئ حسابًا جديدًا في دقيقة.',
              showDismiss: false,
            ),
          ),
        ),
      ),
    );
  }
}
