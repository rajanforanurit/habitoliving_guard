import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habitoliving_shared/services/api/guard_api.dart';
import 'package:habitolivingguard/screens/guard/register_visitor_screen.dart';
import 'package:habitolivingguard/screens/guard/register_delivery_screen.dart';
import 'package:habitolivingguard/screens/guard/returning_person.dart';

void main() {
  const flats = {
    'A': ['101'],
  };
  for (final delivery in [false, true]) {
    final role = delivery ? 'Delivery' : 'Visitor';
    testWidgets(
      '$role autofill clears old details and preserves manual entries',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(420, 1650));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Future<ReturningPerson> lookup(String mobile) async {
          if (mobile == '9876543212') throw TimeoutException('test');
          if (mobile != '9876543210') {
            return ReturningPerson(found: false, mobile: mobile);
          }
          return ReturningPerson(
            found: true,
            mobile: mobile,
            name: 'QA helper',
            vehicleNumber: 'QA11AA1001',
            visitorType: 'GUEST',
            company: 'India Post',
            deliveryType: 'DOCUMENT',
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            home: delivery
                ? RegisterDeliveryScreen(
                    flatsByTower: flats,
                    onLookupPhone: lookup,
                  )
                : RegisterVisitorScreen(
                    flatsByTower: flats,
                    onLookupPhone: lookup,
                  ),
          ),
        );
        final phone = find.byType(TextField).first;
        Future<void> enter(String value) async {
          await tester.enterText(phone, value);
          await tester.pumpAndSettle();
        }

        await enter('9876543210');
        expect(
          find.textContaining(
            delivery ? 'Delivered here before' : 'Returning visitor',
          ),
          findsOneWidget,
        );
        expect(find.text('QA helper'), findsOneWidget);
        expect(find.text('QA11AA1001'), findsOneWidget);
        await enter('9876543212');
        expect(
          find.text('QA helper'),
          findsNothing,
          reason: 'No old identity after a failed lookup',
        );
        expect(find.text('QA11AA1001'), findsNothing);
        await enter('9876543210');
        await tester.enterText(find.byType(TextField).at(1), 'Manually typed');
        await enter('9876543211');
        expect(find.textContaining('fill in the details'), findsOneWidget);
        expect(find.text('Manually typed'), findsOneWidget);
        expect(find.text('QA11AA1001'), findsNothing);
      },
    );
  }

  test(
    'A late lookup cannot replace the result for a corrected number',
    () async {
      final first = Completer<ReturningPerson>();
      final lookup = PhoneLookup(
        (number) async => number == '9876543210'
            ? first.future
            : ReturningPerson(mobile: number, found: false),
      );
      addTearDown(lookup.dispose);
      final stale = lookup.check('9876543210');
      await lookup.check('9876543211');
      first.complete(
        const ReturningPerson(mobile: '9876543210', found: true, name: 'First'),
      );
      expect(await stale, isNull);
      expect(lookup.state, LookupState.isNew);
      expect(lookup.person?.mobile, '9876543211');
    },
  );
}
