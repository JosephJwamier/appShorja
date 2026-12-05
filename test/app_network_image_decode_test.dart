import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/widgets/app_network_image.dart';

void main() {
  int? decode(BoxConstraints c, {double? width, double? height, double dpr = 3}) =>
      AppNetworkImage.decodeWidthFor(c, width: width, height: height, dpr: dpr);

  test('a grid tile decodes at its own size, not the upload size', () {
    // 180 x 180 tile on a 3x phone: 1.5 x 180 x 3 = 810 px wide.
    expect(decode(BoxConstraints.tight(const Size(180, 180))), 810);
  });

  test('a tall card leaves room for a wide photo filling its height', () {
    // 180 x 290 live card: the larger side (290) decides.
    expect(decode(BoxConstraints.tight(const Size(180, 290))), 1305);
  });

  test('an explicit size beats the room around it', () {
    // A 60 x 60 avatar in a 400-wide row.
    expect(
      decode(const BoxConstraints(maxWidth: 400, maxHeight: 400), width: 60, height: 60),
      270,
    );
  });

  test('free height: the width alone, since the photo keeps its ratio', () {
    expect(decode(const BoxConstraints(maxWidth: 300)), 900);
  });

  test('big places decode the file as it is', () {
    // 411 x 600 at 3x would need more than the 2000 px uploads have.
    expect(decode(BoxConstraints.tight(const Size(411, 600))), isNull);
  });

  test('no width known: decode as it is', () {
    expect(decode(const BoxConstraints()), isNull);
    expect(decode(const BoxConstraints(), width: double.infinity), isNull);
  });
}
