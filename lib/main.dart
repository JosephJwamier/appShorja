import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'providers/auth_provider.dart';
import 'providers/items_provider.dart';
import 'providers/notifications_provider.dart';
import 'providers/chats_provider.dart';
import 'providers/category_provider.dart';
import 'providers/home_items_provider.dart';
import 'providers/home_feed_provider.dart';
import 'providers/following_provider.dart';
import 'providers/recommended_items_provider.dart';
import 'providers/recommended_listings_provider.dart';
import 'providers/my_items_provider.dart';
import 'providers/auctions_provider.dart';
import 'providers/representative_requests_provider.dart';
import 'providers/store_provider.dart';
import 'providers/ledger_provider.dart';
import 'providers/live_sessions_provider.dart';
import 'providers/reels_provider.dart';
import 'providers/wallet_provider.dart';
import 'providers/transfers_provider.dart';
import 'providers/reservations_badge_provider.dart';
import 'features/location/providers/location_provider.dart';
import 'theme/app_colors.dart';
import 'screens/update_required_screen.dart';
import 'services/app_version_service.dart';
import 'screens/main_shell.dart';
import 'services/notification_service.dart';
import 'services/notification_navigator.dart';
import 'services/deep_link_service.dart';
import 'services/analytics_service.dart';
import 'screens/onboarding_screen.dart';
import 'widgets/legal/consent_gate.dart';
import 'firebase_options.dart';
import 'widgets/system_nav_inset.dart';

final _notificationsProvider = NotificationsProvider();
// Singleton (not `create:`-provided) so the FCM foreground handler below —
// which runs before runApp() and has no BuildContext — can reach the exact
// same instance the widget tree uses, the same way _notificationsProvider
// already does.
final _chatsProvider = ChatsProvider();
final navigatorKey = GlobalKey<NavigatorState>();

/// Screen-view + custom event tracking. Safe to call on web/before Firebase
/// init too — the underlying plugin no-ops there.
final analytics = AppAnalytics.instance;

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    if (!kIsWeb) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );

      // Crash reporting: don't pollute production crash data with reports
      // from local debug runs.
      await FirebaseCrashlytics.instance
          .setCrashlyticsCollectionEnabled(!kDebugMode);
      FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
      PlatformDispatcher.instance.onError = (error, stack) {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
        return true;
      };

      await NotificationService.initialize(
        onReceived: (title, body, type, data) {
          _notificationsProvider.addNotification(
            title: title,
            body: body,
            type: type,
            data: data,
          );
          // The badge on MainShell's "المحادثات" tab and the unread state
          // inside the list only reflected whatever was loaded at login or
          // the last manual refresh — a message arriving while the user was
          // elsewhere in the app never updated either. A push notification
          // is the only live signal available for that (there's no
          // app-wide inbox websocket, only per-open-thread ones).
          //
          // handleIncomingMessagePush patches the existing tile straight
          // from the push payload (no network call) when possible, only
          // falling back to a full refetch the first time a chat is seen.
          if (type == 'new_message') {
            _chatsProvider.handleIncomingMessagePush(data);
          }
        },
        onTap: (type, data) {
          final ctx = navigatorKey.currentContext;
          if (ctx != null) navigateForNotificationTap(ctx, type, data);
        },
      );
    }

    DeepLinkService.instance.init(navigatorKey);

    runApp(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AuthProvider()),
          ChangeNotifierProvider(create: (_) => ItemsProvider()),
          ChangeNotifierProvider(create: (_) => MyItemsProvider()),
          ChangeNotifierProvider(create: (_) => AuctionsProvider()),
          ChangeNotifierProvider(
              create: (_) => RepresentativeRequestsProvider()),
          ChangeNotifierProvider(create: (_) => StoreProvider()),
          ChangeNotifierProvider(create: (_) => LedgerProvider()),
          ChangeNotifierProvider(create: (_) => LiveSessionsProvider()),
          ChangeNotifierProvider(create: (_) => ReelsProvider()),
          ChangeNotifierProvider(create: (_) => WalletProvider()),
          ChangeNotifierProvider(create: (_) => TransfersProvider()),
          ChangeNotifierProvider(create: (_) => ReservationsBadgeProvider()),
          ChangeNotifierProvider(create: (_) => LocationProvider()),
          ChangeNotifierProvider(create: (_) => CategoryProvider()),
          ChangeNotifierProvider(create: (_) => HomeItemsProvider()),
          ChangeNotifierProvider(create: (_) => HomeFeedProvider()),
          ChangeNotifierProvider(create: (_) => FollowingProvider()),
          ChangeNotifierProvider(create: (_) => RecommendedItemsProvider()),
          ChangeNotifierProvider(create: (_) => RecommendedListingsProvider()),
          ChangeNotifierProvider.value(value: _chatsProvider),
          ChangeNotifierProvider.value(value: _notificationsProvider),
        ],
        child: const MyApp(),
      ),
    );
  }, (error, stack) {
    // Errors thrown outside the Flutter framework (e.g. in a bare async gap)
    // never reach FlutterError.onError — this zone is the catch-all for those.
    if (!kIsWeb) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    }
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'الشورجة',
      debugShowCheckedModeBanner: false,
      // عربي أياً كانت لغة الهاتف. بلا هذا كان اتجاه التطبيق من اليسار:
      // كل شاشة تضع Directionality لنفسها، والنوافذ والقوائم المنبثقة
      // ومنتقي التاريخ — وهي مسارات جديدة لا ترث اتجاه الشاشة — من اليسار
      // بنصّ عربي مُحاذى يساراً. الأرقام تبقى 0-9: رموز intl للعربية كذلك.
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Firebase isn't initialized on web (see main()), so the observer
      // would crash trying to reach an app that was never set up.
      navigatorObservers: [
        SystemNavInset.observer,
        if (!kIsWeb) FirebaseAnalyticsObserver(analytics: analytics),
      ],
      // كل الشاشات فوق شريط أزرار النظام، لا تحته (Android 15 فما بعد).
      builder: (context, child) =>
          SystemNavInset(child: child ?? const SizedBox.shrink()),
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AppColors.surface,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.primary,
          primary: AppColors.primary,
          onPrimary: AppColors.onPrimary,
          secondary: AppColors.secondary,
          tertiary: AppColors.tertiaryContainer,
          surface: AppColors.surface,
          onSurface: AppColors.onSurface,
          error: AppColors.error,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.primary,
          elevation: 0,
          centerTitle: true,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.onPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

const _onboardingSeenKey = 'has_seen_onboarding';

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  late final Future<void> _initFuture;
  bool _hasSeenOnboarding = false;

  /// غير null حين تكون هذه النسخة أقدم مما يخدمه الخادم.
  VersionPolicy? _updateRequired;

  late final AuthProvider _auth;
  bool _wasLoggedIn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth = Provider.of<AuthProvider>(context, listen: false);
    _auth.addListener(_onAuthChanged);
    _initFuture = _init();
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// الخروج — بالزرّ أو بحذف الحساب أو بانتهاء الجلسة — يمسح من الذاكرة
  /// كل ما كان لذلك الحساب. المزوّدات تعيش طوال عمر التطبيق، فبدون هذا
  /// رأى من يمسك الهاتف بعده «من متابعاتك» لصاحبه في الصفحة الرئيسية.
  void _onAuthChanged() {
    final loggedIn = _auth.isLoggedIn;
    if (_wasLoggedIn && !loggedIn) {
      context.read<FollowingProvider>().clearForSignOut();
      context.read<ChatsProvider>().clearForSignOut();
      context.read<WalletProvider>().clearForSignOut();
      context.read<MyItemsProvider>().clearForSignOut();
      context.read<ReservationsBadgeProvider>().clearForSignOut();
      context.read<TransfersProvider>().clearForSignOut();
      context.read<RepresentativeRequestsProvider>().clearForSignOut();
      context.read<StoreProvider>().clearForSignOut();
      context.read<ReelsProvider>().clearForSignOut();
      context.read<LedgerProvider>().clear();
      context.read<HomeFeedProvider>().clear();
    }
    _wasLoggedIn = loggedIn;
  }

  // يُعاد السؤال عند العودة إلى التطبيق، لا عند الإقلاع وحده: تطبيقٌ
  // يبقى في الذاكرة أياماً لن يُقلع من جديد، وسيمرّ عليه رفع الحدّ.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkVersion();
  }

  Future<void> _checkVersion() async {
    final policy = await AppVersionService().blockingPolicy();
    if (mounted && policy != _updateRequired) {
      setState(() => _updateRequired = policy);
    }
  }

  Future<void> _init() async {
    // Resolve every provider before the first await: the gate can be
    // disposed while SharedPreferences is still loading (app backgrounded
    // during a cold start), and a BuildContext must not be read after that.
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final notifications =
        Provider.of<NotificationsProvider>(context, listen: false);
    final chats = Provider.of<ChatsProvider>(context, listen: false);

    // بالتوازي مع الدخول التلقائي لا قبله: لا يُضيف وقتاً إلى الإقلاع.
    final versionCheck = AppVersionService().blockingPolicy();
    final prefs = await SharedPreferences.getInstance();
    _hasSeenOnboarding = prefs.getBool(_onboardingSeenKey) ?? false;
    _updateRequired = await versionCheck;
    if (_updateRequired != null) return;
    await auth.tryAutoLogin(
      notificationsProvider: notifications,
      chatsProvider: chats,
    );
  }

  Future<void> _completeOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardingSeenKey, true);
    if (mounted) setState(() => _hasSeenOnboarding = true);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _initFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        // قبل كل شيء آخر، حتى شاشة التعريف: نسخة لا يخدمها الخادم لا
        // تصلح لأي شاشة بعدها.
        final updateRequired = _updateRequired;
        if (updateRequired != null) {
          return UpdateRequiredScreen(policy: updateRequired);
        }
        return Consumer<AuthProvider>(
          builder: (context, auth, _) {
            // Shown once ever per install — introduces the app before the
            // first run, not shown again for returning users.
            if (!_hasSeenOnboarding) {
              return OnboardingScreen(onDone: _completeOnboarding);
            }

            // No login wall. A visitor lands in the shell and can browse
            // items, auctions and reels; requireAuth() (lib/utils/auth_gate)
            // asks for an account at the moment one is actually needed. The
            // old gate here demanded a password before showing a single
            // product — the one screen that has to earn the signup was the
            // one nobody could reach.
            if (!auth.isLoggedIn) {
              // مفتاح مختلف عمداً. لو شارك الضيف مفتاح المستخدم الداخل،
              // لنقل Flutter حالة MainShell نفسها بين الفرعين بدل إنشائها
              // — فلا يُستدعى initState، ولا يُعاد أي تحميل.
              //
              // وكل تبويب يبدأ بـ `if (token == null) return;`، وقد بُني
              // كاملاً أثناء التصفّح كضيف (IndexedStack يبني الجميع فوراً).
              // فيبقى بعد الدخول على فراغه: المتجر غير محمَّل، وزرّا
              // «ريلزاتي» و«بثّ الآن» معلّقان على myStore != null فيختفيان.
              //
              // المفتاح المختلف يُسقط هيكل الضيف ويبني آخر عند الدخول،
              // فتُعاد كل تحميلات initState ومعها رمز حقيقي هذه المرة.
              return const MainShell(key: ValueKey('guestShell'));
            }

            final pendingType = NotificationService.pendingTapType;
            final pendingData = NotificationService.pendingTapData;
            if (pendingType != null && pendingData != null) {
              NotificationService.pendingTapType = null;
              NotificationService.pendingTapData = null;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                navigateForNotificationTap(context, pendingType, pendingData);
              });
            }
            // بوابة الموافقة: تُلزم المستخدم بالموافقة على أي شروط/سياسة
            // محدّثة قبل استخدام التطبيق (إعادة الموافقة عند التحديث).
            return ConsentGate(child: MainShell(key: mainShellKey));
          },
        );
      },
    );
  }
}
