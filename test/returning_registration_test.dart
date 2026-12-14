import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:habitoliving_shared/services/api/guard_api.dart';
import 'package:habitolivingguard/screens/guard/register_delivery_screen.dart';
import 'package:habitolivingguard/screens/guard/register_visitor_screen.dart';
import 'package:habitolivingguard/screens/guard/returning_person.dart';
import 'package:habitolivingguard/screens/guard/tower_flat_selector.dart';
import 'package:material_ui/material_ui.dart';

const _flats = {
  'Tower A': ['A-101'],
  'Tower B': ['B-201', 'B-202'],
};
const _flatIds = {'A-101': 'flat-a', 'B-201': 'flat-b', 'B-202': 'flat-c'};
const _returningMobile = '9876543210';
const _newMobile = '9876543211';

final _phone = _textField('10-digit mobile number');
final _visitorName = _textField("Enter visitor's full name");
final _deliveryName = _textField("Delivery person's full name");
final _vehicle = _textField('e.g. HR 26 AB 1234');
final _approval = find.widgetWithText(FilledButton, 'Send for Approval');

Finder _textField(String hint) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.hintText == hint,
  description: 'Text field with hint "$hint"',
);

String _value(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

bool _approvalEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_approval).onPressed != null;

Future<void> _mount(
  WidgetTester tester,
  Widget child, {
  double height = 1200,
}) async {
  await tester.binding.setSurfaceSize(Size(420, height));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: child));
  await tester.pump();
}

Iterable<String> _sections(WidgetTester tester) => tester
    .widgetList<GateSection>(find.byType(GateSection))
    .map((section) => section.title);

void main() {
  testWidgets(
    'returning visitor fills the form and uses the current property label',
    (tester) async {
      final lookup = Completer<ReturningPerson>();
      final submitted = <VisitorSubmission>[];
      var directory = _flats;
      var ids = _flatIds;
      late StateSetter updateDirectory;
      await _mount(
        tester,
        StatefulBuilder(
          builder: (context, setState) {
            updateDirectory = setState;
            return RegisterVisitorScreen(
              flatsByTower: directory,
              flatIds: ids,
              onLookupPhone: (mobile) {
                expect(mobile, _returningMobile);
                return lookup.future;
              },
              onSubmit: submitted.add,
            );
          },
        ),
        height: 1600,
      );

      expect(_sections(tester), [
        'Phone Number',
        'Visitor Name',
        'Purpose of Visit',
        'Visitor Photo',
        'Related Property (House / Flat / Villa)',
        'Vehicle Number',
      ]);
      expect(_approvalEnabled(tester), isFalse);
      await tester.enterText(_phone, '+91 98765 43210');
      await tester.pump();
      expect(_value(tester, _phone), _returningMobile);
      expect(_approvalEnabled(tester), isFalse);
      lookup.complete(
        const ReturningPerson(
          found: true,
          mobile: _returningMobile,
          name: 'Returning Visitor',
          purpose: 'Water purifier repair',
          visitorType: 'SERVICE_PROVIDER',
          flatId: 'flat-b',
          flatLabel: 'Old label',
          vehicleNumber: 'KA 01 AB 1234',
          photoFileId: 'visitor-photo',
        ),
      );
      await tester.pumpAndSettle();

      expect(_value(tester, _visitorName), 'Returning Visitor');
      expect(_value(tester, _vehicle), 'KA 01 AB 1234');
      final purposeDetails = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Purpose details',
      );
      expect(_value(tester, purposeDetails), 'Water purifier repair');
      expect(find.text('Tower B  •  Flat B-201'), findsOneWidget);
      expect(
        tester.widget<SavedPhoto>(find.byType(SavedPhoto)).fileId,
        'visitor-photo',
      );
      expect(submitted, isEmpty);
      expect(_approvalEnabled(tester), isTrue);

      updateDirectory(() {
        directory = {
          ..._flats,
          'Tower B': ['Garden Unit', 'B-202'],
        };
        ids = {'A-101': 'flat-a', 'Garden Unit': 'flat-b', 'B-202': 'flat-c'};
      });
      await tester.pumpAndSettle();
      expect(find.text('Tower B  •  Flat Garden Unit'), findsOneWidget);

      await tester.enterText(_visitorName, 'Verified Visitor');
      await tester.enterText(purposeDetails, 'Filter replacement');
      tester.testTextInput.hide();
      await tester.pump();
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('B-202'));
      await tester.pumpAndSettle();
      expect(submitted, isEmpty);
      await tester.tap(_approval);

      expect(submitted.single.name, 'Verified Visitor');
      expect(submitted.single.phone, _returningMobile);
      expect(submitted.single.purpose, VisitorPurpose.service);
      expect(submitted.single.purposeDetails, 'Filter replacement');
      expect(submitted.single.flat, 'B-202');
      expect(submitted.single.savedPhotoFileId, 'visitor-photo');
      expect(submitted.single.vehicle, 'KA 01 AB 1234');
    },
  );

  testWidgets('returning delivery fills the form and waits for approval tap', (
    tester,
  ) async {
    final submitted = <DeliverySubmission>[];
    await _mount(
      tester,
      RegisterDeliveryScreen(
        flatsByTower: _flats,
        flatIds: _flatIds,
        onCapturePhoto: () async => null,
        onLookupPhone: (mobile) async {
          expect(mobile, _returningMobile);
          return const ReturningPerson(
            found: true,
            mobile: _returningMobile,
            name: 'Returning Courier',
            deliveryType: 'FOOD',
            company: 'Swiggy',
            flatId: 'flat-a',
            flatLabel: 'A-101',
            vehicleNumber: 'KA 02 AB 6789',
            photoFileId: 'delivery-photo',
          );
        },
        onSubmit: submitted.add,
      ),
    );

    expect(_sections(tester), [
      'Phone Number',
      'Name',
      'Purpose',
      'Photo',
      'Related Property (House / Flat / Villa)',
      'Vehicle Number',
    ]);
    expect(_approvalEnabled(tester), isFalse);
    await tester.enterText(_phone, _returningMobile);
    await tester.pumpAndSettle();

    expect(_value(tester, _deliveryName), 'Returning Courier');
    expect(_value(tester, _vehicle), 'KA 02 AB 6789');
    expect(find.text('Tower A  •  Flat A-101'), findsOneWidget);
    expect(
      tester.widget<SavedPhoto>(find.byType(SavedPhoto)).fileId,
      'delivery-photo',
    );
    expect(submitted, isEmpty);
    expect(_approvalEnabled(tester), isTrue);
    await tester.enterText(_deliveryName, 'Verified Courier');
    await tester.pump();
    await tester.tap(_approval);

    expect(submitted.single.agentMobile, _returningMobile);
    expect(submitted.single.agentName, 'Verified Courier');
    expect(submitted.single.brand, DeliveryBrand.swiggy);
    expect(submitted.single.category, DeliveryCategory.food);
    expect(submitted.single.flat, 'A-101');
    expect(submitted.single.savedPhotoFileId, 'delivery-photo');
    expect(submitted.single.vehicle, 'KA 02 AB 6789');
  });

  for (final isDelivery in [false, true]) {
    final kind = isDelivery ? 'delivery' : 'visitor';
    final outcome = isDelivery ? 'lookup fails' : 'the new number has no match';
    testWidgets('replacing the $kind phone clears saved values when $outcome', (
      tester,
    ) async {
      final replacement = Completer<ReturningPerson>();
      Future<ReturningPerson> lookup(String mobile) => mobile == _newMobile
          ? replacement.future
          : Future.value(
              const ReturningPerson(
                found: true,
                mobile: _returningMobile,
                name: 'Previous Person',
                company: 'Swiggy',
                deliveryType: 'FOOD',
                flatId: 'flat-b',
                flatLabel: 'B-201',
                photoFileId: 'previous-photo',
                vehicleNumber: 'KA 01 AB 1234',
              ),
            );
      var submitCount = 0;
      await _mount(
        tester,
        isDelivery
            ? RegisterDeliveryScreen(
                flatsByTower: _flats,
                flatIds: _flatIds,
                onCapturePhoto: () async => null,
                onLookupPhone: lookup,
                onSubmit: (_) => submitCount++,
              )
            : RegisterVisitorScreen(
                flatsByTower: _flats,
                flatIds: _flatIds,
                onLookupPhone: lookup,
                onSubmit: (_) => submitCount++,
              ),
      );
      final name = isDelivery ? _deliveryName : _visitorName;
      await tester.enterText(_phone, _returningMobile);
      await tester.pumpAndSettle();
      expect(_value(tester, name), 'Previous Person');
      expect(_approvalEnabled(tester), isTrue);

      await tester.enterText(_phone, _newMobile);
      await tester.pump();
      expect(_value(tester, name), isEmpty);
      expect(_value(tester, _vehicle), isEmpty);
      expect(find.byType(SavedPhoto), findsNothing);
      expect(find.text('Tower B  •  Flat B-201'), findsNothing);
      expect(_approvalEnabled(tester), isFalse);

      await tester.enterText(name, 'New Person');
      if (isDelivery) {
        replacement.completeError(StateError('Lookup failed'));
      } else {
        replacement.complete(
          const ReturningPerson(found: false, mobile: _newMobile),
        );
      }
      await tester.pumpAndSettle();
      expect(_value(tester, name), 'New Person');
      expect(
        find.text(
          isDelivery
              ? 'Could not check this number. Fill in the details.'
              : 'New visitor — fill in the details',
        ),
        findsOneWidget,
      );
      expect(_approvalEnabled(tester), isFalse);
      expect(submitCount, 0);
    });
  }

  test('closing the form discards a pending phone lookup', () async {
    final response = Completer<ReturningPerson>();
    final lookup = PhoneLookup((_) => response.future);
    var changes = 0;
    lookup.addListener(() => changes++);
    final pending = lookup.check(_returningMobile);
    lookup.dispose();
    response.complete(
      const ReturningPerson(found: false, mobile: _returningMobile),
    );
    await pending;
    expect(changes, 1);
  });

  test('an older response cannot overwrite the latest lookup', () async {
    final original = Completer<ReturningPerson>();
    final replacement = Completer<ReturningPerson>();
    final lookup = PhoneLookup(
      (mobile) =>
          mobile == _returningMobile ? original.future : replacement.future,
    );
    addTearDown(lookup.dispose);
    final first = lookup.check(_returningMobile);
    final second = lookup.check(_newMobile);
    replacement.complete(
      const ReturningPerson(found: true, mobile: _newMobile, name: 'Second'),
    );
    await second;
    original.complete(
      const ReturningPerson(
        found: true,
        mobile: _returningMobile,
        name: 'First',
      ),
    );
    await first;
    expect(lookup.person?.name, 'Second');
  });
}
