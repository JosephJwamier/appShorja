import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/utils/bidi.dart';

void main() {
  group('textDirectionOf', () {
    test('Arabic text is right-to-left', () {
      expect(textDirectionOf('منتج ممتاز'), TextDirection.rtl);
    });

    test('English text is left-to-right', () {
      expect(textDirectionOf('Great product!'), TextDirection.ltr);
    });

    test('the first strong letter decides, not the majority', () {
      expect(textDirectionOf('iPhone 15 جديد بالكرتون'), TextDirection.ltr);
      expect(textDirectionOf('جديد iPhone 15 Pro Max'), TextDirection.rtl);
    });

    test('digits, symbols and emoji are skipped', () {
      expect(textDirectionOf('15,000 👍 ok'), TextDirection.ltr);
      expect(textDirectionOf('😂😂 حلو'), TextDirection.rtl);
      // الأرقام العربية-الهندية أرقام لا حروف، فلا تقرّر الاتجاه.
      expect(textDirectionOf('٣ items'), TextDirection.ltr);
      expect(textDirectionOf('۲۵ pcs'), TextDirection.ltr);
    });

    test('text with no letters takes the fallback', () {
      expect(textDirectionOf(''), TextDirection.rtl);
      expect(textDirectionOf('0770 123 4567'), TextDirection.rtl);
      expect(
        textDirectionOf('+964', fallback: TextDirection.ltr),
        TextDirection.ltr,
      );
    });

    test('Persian and Kurdish letters count as right-to-left', () {
      expect(textDirectionOf('ڕۆژباش'), TextDirection.rtl);
      expect(textDirectionOf('گوشی'), TextDirection.rtl);
    });

    test('accented Latin and Cyrillic count as left-to-right', () {
      expect(textDirectionOf('Écran neuf'), TextDirection.ltr);
      expect(textDirectionOf('Новый'), TextDirection.ltr);
    });
  });

  group('titleDirectionOf', () {
    test('a title with no Arabic letter is left-to-right', () {
      expect(titleDirectionOf('iPhone 15 Pro (256GB)'), TextDirection.ltr);
      expect(titleDirectionOf('Nike Air Max 270'), TextDirection.ltr);
    });

    test('any Arabic letter keeps the title right-to-left', () {
      // البائع يكتب الماركة أولاً؛ من اليمين تُقرأ كما كتبها.
      expect(titleDirectionOf('iPhone 15 Pro مستعمل نظيف'), TextDirection.rtl);
      expect(titleDirectionOf('حذاء Nike أصلي'), TextDirection.rtl);
      expect(titleDirectionOf('ڕۆژباش'), TextDirection.rtl);
    });

    test('digits and symbols alone read left-to-right', () {
      expect(titleDirectionOf('0770 123 4567'), TextDirection.ltr);
      expect(titleDirectionOf(''), TextDirection.ltr);
    });
  });

  group('isolate', () {
    test('a Latin name is isolated left-to-right (LRI … PDI)', () {
      final s = isolate('Nike Air');
      expect(s.codeUnitAt(0), 0x2066);
      expect(s.codeUnitAt(s.length - 1), 0x2069);
      expect(s.substring(1, s.length - 1), 'Nike Air');
    });

    test('a name with Arabic is isolated right-to-left (RLI … PDI)', () {
      final s = isolate('iPhone 15 مستعمل');
      expect(s.codeUnitAt(0), 0x2067);
      expect(s.codeUnitAt(s.length - 1), 0x2069);
      expect(s.substring(1, s.length - 1), 'iPhone 15 مستعمل');
    });

    test('keeps Arabic text unchanged inside the marks', () {
      final s = isolate('حذاء');
      expect(s.codeUnitAt(0), 0x2067);
      expect(s.substring(1, s.length - 1), 'حذاء');
    });
  });

  group('isolateLtr', () {
    test('wraps in left-to-right isolate marks (LRI … PDI)', () {
      final s = isolateLtr('+964 770 123 4567');
      expect(s.codeUnitAt(0), 0x2066);
      expect(s.codeUnitAt(s.length - 1), 0x2069);
      expect(s.substring(1, s.length - 1), '+964 770 123 4567');
    });
  });

  testWidgets(
    'an English comment renders left-to-right inside the Arabic app',
    (tester) async {
      const comment = 'Great product!';
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Text(comment, textDirection: textDirectionOf(comment)),
        ),
      );
      final text = tester.widget<Text>(find.text(comment));
      expect(text.textDirection, TextDirection.ltr);
    },
  );

  testWidgets('an English product title renders left-to-right', (tester) async {
    const title = 'iPhone 15 Pro (256GB)';
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Text(title, textDirection: titleDirectionOf(title)),
      ),
    );
    final text = tester.widget<Text>(find.text(title));
    expect(text.textDirection, TextDirection.ltr);
  });
}
