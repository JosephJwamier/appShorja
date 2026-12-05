import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_colors.dart';

/// يرفع التطبيق كله فوق شريط أزرار النظام (الرجوع، الرئيسية، القائمة).
///
/// من Android 15 يُرسم كل تطبيق حتى حافة الشاشة، ويُرسم ذلك الشريط فوق
/// أسفل كل شاشة. فما وُضع هناك يقع تحته ولا يُضغط: آخر زر في نموذج طويل
/// («رفع المنتج»)، أو شريط سفلي مبني باليد، أو أسفل نافذة منبثقة. ولا
/// ترفعه من نفسها إلا عناصر قليلة، مثل NavigationBar وListView بلا حشوة.
///
/// إصلاح كل شاشة وحدها يفوّت الشاشة التالية التي تُكتب. لذلك يُرفع
/// التطبيق مرة واحدة من الجذر (MaterialApp.builder)، كما كان قبل Android
/// 15. وما تحت الشريط يُلوَّن بلون الشاشة الظاهرة (انظر [NavStrip])، كما
/// كان النظام يلوّن شريطه.
class SystemNavInset extends StatelessWidget {
  const SystemNavInset({super.key, required this.child});

  final Widget child;

  /// يضاف إلى MaterialApp.navigatorObservers: يعرف أيّ مسار في الأعلى.
  static final observer = NavStripObserver();

  /// لون الشريط حين لا تطلب الشاشة الظاهرة غيره: خلفية الشاشات.
  static const defaultColor = AppColors.surface;

  static final ValueNotifier<Color> color = ValueNotifier(defaultColor);

  @override
  Widget build(BuildContext context) {
    // البنية ثابتة دائماً، حتى حين لا شريط (لوحة المفاتيح مفتوحة، أو
    // إخفاء أزرار النظام): لو تغيّر شكل الشجرة هنا لأُعيد بناء التطبيق كله
    // وضاعت حالة كل شاشة مفتوحة. والحشوة تتبع MediaQuery.padding، وهي صفر
    // ما دامت لوحة المفاتيح مفتوحة، فلا تُضاف فوقها.
    return ValueListenableBuilder<Color>(
      valueListenable: color,
      builder: (context, stripColor, child) =>
          ColoredBox(color: stripColor, child: child),
      child: SafeArea(
        top: false,
        left: false,
        right: false,
        child: child,
      ),
    );
  }
}

/// شاشة تطلب لوناً للشريط تحت أزرار النظام ما دامت هي في الأعلى. مثلاً
/// الأسود للبث والريلز وعارض الصور، ولون الشريط السفلي في الهيكل الرئيسي.
/// الافتراضي هنا الأسود لأن أكثر من يطلب لوناً شاشات داكنة.
mixin NavStrip<T extends StatefulWidget> on State<T> {
  Color get navStripColor => Colors.black;

  Route<dynamic>? _stripRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == null || identical(route, _stripRoute)) return;
    if (_stripRoute != null) SystemNavInset.observer.unregister(_stripRoute!);
    _stripRoute = route;
    SystemNavInset.observer.register(route, navStripColor);
  }

  @override
  void dispose() {
    if (_stripRoute != null) SystemNavInset.observer.unregister(_stripRoute!);
    super.dispose();
  }
}

/// [NavStrip] لشاشة بلا حالة، مثل عارض صورة يُبنى داخل MaterialPageRoute.
class NavStripColor extends StatefulWidget {
  const NavStripColor({
    super.key,
    this.color = Colors.black,
    required this.child,
  });

  final Color color;
  final Widget child;

  @override
  State<NavStripColor> createState() => _NavStripColorState();
}

class _NavStripColorState extends State<NavStripColor> with NavStrip {
  @override
  Color get navStripColor => widget.color;

  @override
  Widget build(BuildContext context) => widget.child;
}

/// يتابع المسار الأعلى في الـNavigator الرئيسي، ويلوّن الشريط بما طلبه.
///
/// المسار الأعلى أيّاً كان نوعه، والنوافذ المنبثقة منها: نافذة سفلية فاتحة
/// فوق بث داكن يقع أسفلها على الشريط، فلونه لونها.
class NavStripObserver extends NavigatorObserver {
  Route<dynamic>? _top;
  final _colors = <Route<dynamic>, Color>{};
  bool _scheduled = false;

  @visibleForTesting
  Route<dynamic>? get top => _top;

  void register(Route<dynamic> route, Color color) {
    _colors[route] = color;
    _schedule();
  }

  void unregister(Route<dynamic> route) {
    if (_colors.remove(route) != null) _schedule();
  }

  /// اللون الذي يجب أن يكون الآن.
  @visibleForTesting
  Color get wanted => _colors[_top] ?? SystemNavInset.defaultColor;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _top = route;
    _schedule();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _top = previousRoute;
    _schedule();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // إزالة مسار تحت الأعلى (pushAndRemoveUntil) لا تغيّر ما يُرى.
    if (!identical(route, _top)) return;
    _top = previousRoute;
    _schedule();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (!identical(oldRoute, _top)) return;
    _top = newRoute;
    _schedule();
  }

  /// قد يُستدعى أثناء بناء مسار، وتغيير اللون يعيد بناء ما فوق الـNavigator
  /// كله. فيؤجَّل إلى ما بعد الإطار، ويُجمع ما يتغيّر في الإطار الواحد.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      SystemNavInset.color.value = wanted;
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }
}
