import 'package:flutter/widgets.dart';

/// يملك [TextEditingController] لنافذة حوار، ويحرّره حين تُزال النافذة من
/// الشجرة، أي بعد انتهاء حركة إغلاقها.
///
/// المتحكّم المُنشأ قبل `showDialog` كان أمامه خياران سيّئان:
/// - يُترك بلا تحرير، فيبقى في الذاكرة مع مستمعيه.
/// - يُحرَّر بعد `await` مباشرة، والنافذة ما زالت تختفي وحقلها مركّب.
///   فقدان التركيز أثناء الإغلاق يكتب في المتحكّم المحرَّر فيُرمى خطأ.
///
/// لذلك تُرجع النافذة النصّ نفسه عبر `Navigator.pop` بدل أن يُقرأ المتحكّم
/// بعد الإغلاق.
class TextControllerScope extends StatefulWidget {
  const TextControllerScope({
    super.key,
    this.initialText,
    required this.builder,
  });

  final String? initialText;
  final Widget Function(BuildContext context, TextEditingController controller)
      builder;

  @override
  State<TextControllerScope> createState() => _TextControllerScopeState();
}

class _TextControllerScopeState extends State<TextControllerScope> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
