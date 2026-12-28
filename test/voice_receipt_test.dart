import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habitolivingguard/screens/guard/voice_assistant.dart';

void main() {
  testWidgets(
    'registration distinguishes pending approval from approved entry',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> show(String status, String message, {bool hindi = false}) =>
          tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: AssistantReceipt(
                  hindi: hindi,
                  message: message,
                  status: status,
                  destination: 'B-302',
                  name: 'Demo Courier',
                  company: 'Amazon',
                ),
              ),
            ),
          );
      await show('PENDING_APPROVAL', 'Registered');
      expect(find.text('Request sent'), findsOneWidget);
      expect(find.textContaining('B-302'), findsOneWidget);
      expect(find.text('Waiting for resident approval'), findsOneWidget);
      await show('PENDING_APPROVAL', 'Registered', hindi: true);
      expect(find.text('अनुरोध भेज दिया गया'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await show('APPROVED', 'Approved. Entry has not been recorded.');
      expect(find.text('Request sent'), findsNothing);
      expect(
        find.textContaining('Entry has not been recorded'),
        findsOneWidget,
      );
    },
  );
}
