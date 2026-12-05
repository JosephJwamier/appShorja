import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_app/widgets/text_controller_scope.dart';

void main() {
  testWidgets(
      'the dialog hands back what was typed and frees its controller '
      'only once it is gone', (tester) async {
    TextEditingController? seen;
    String? result;

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showDialog<String>(
              context: context,
              builder: (ctx) => TextControllerScope(
                initialText: 'old',
                builder: (ctx, controller) {
                  seen = controller;
                  return AlertDialog(
                    content: TextField(controller: controller, autofocus: true),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, controller.text),
                        child: const Text('ok'),
                      ),
                    ],
                  );
                },
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(seen!.text, 'old');

    await tester.enterText(find.byType(TextField), 'سبب الرفض');
    await tester.tap(find.text('ok'));
    await tester.pump(); // the closing animation has started

    // Still on screen: the controller must still be usable.
    void listener() {}
    seen!.addListener(listener);
    seen!.removeListener(listener);

    await tester.pumpAndSettle();
    expect(result, 'سبب الرفض');
    // Gone: the controller was disposed with it.
    expect(() => seen!.addListener(listener), throwsFlutterError);
  });
}
