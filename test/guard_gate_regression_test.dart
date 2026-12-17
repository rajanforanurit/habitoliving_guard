import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habitoliving_shared/models/resident.dart';
import 'package:habitoliving_shared/models/society.dart';
import 'package:habitoliving_shared/services/api_client.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/primitives.dart';
import 'package:habitolivingguard/screens/guard/gate_home_screen.dart';
import 'package:habitolivingguard/screens/guard/guard_profile_screen.dart';
import 'package:habitolivingguard/screens/guard/register_delivery_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  String? staffErrorLocation;
  final requests = <Uri>[];

  setUp(() {
    staffErrorLocation = null;
    requests.clear();
  });

  setUpAll(() {
    http.runWithClient(
      () => AppServices.instance.api,
      () => MockClient((request) async {
        requests.add(request.url);
        final staff = request.url.path.endsWith('/calls/staff');
        if (staff && staffErrorLocation != null) {
          return http.Response(
            jsonEncode({
              'success': false,
              'error': {
                'code': 'VALIDATION_ERROR',
                'details': [
                  {
                    'location': staffErrorLocation,
                    'path': 'id',
                    'message': 'Invalid id',
                  },
                ],
              },
            }),
            422,
            headers: {'content-type': 'application/json'},
          );
        }
        final admins =
            request.url.path.endsWith('/calls/contacts') &&
            request.url.queryParameters['role'] == 'SOCIETY_ADMIN';
        final residents =
            request.url.path.endsWith('/calls/contacts') &&
            request.url.queryParameters['role'] == 'RESIDENT';
        return http.Response(
          jsonEncode({
            'success': true,
            'data': request.url.path.startsWith('/api/v1/guard/')
                ? {'name': 'Main gate'}
                : [
                    if (staff)
                      {
                        'name': 'Mina',
                        'role': 'MAID',
                        'phone': '+919876543210',
                      },
                    if (admins)
                      {
                        'userId': 'admin',
                        'name': 'Nina',
                        'role': 'SOCIETY_ADMIN',
                      },
                    if (residents)
                      {
                        'userId': 'resident',
                        'name': 'Arun',
                        'role': 'RESIDENT',
                      },
                  ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test(
    'older backend validation falls back to society admin contacts',
    () async {
      staffErrorLocation = 'params';
      final staff = await AppServices.instance.callApi.guardStaff(
        search: ' Nina ',
      );
      expect(staff.single.userId, 'admin');
      expect(requests.last.queryParameters, {
        'limit': '100',
        'role': 'SOCIETY_ADMIN',
        'search': 'Nina',
      });
    },
  );

  test(
    'staff query validation still surfaces without another request',
    () async {
      staffErrorLocation = 'query';
      await expectLater(
        AppServices.instance.callApi.guardStaff(),
        throwsA(
          isA<ApiException>().having((e) => e.statusCode, 'statusCode', 422),
        ),
      );
      expect(requests.single.path, endsWith('/calls/staff'));
    },
  );

  testWidgets('Profile insets cards and labels and scrolls to the account', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: GuardProfileScreen()));
    await tester.pumpAndSettle();

    final identity = tester.getRect(find.byType(Panel).first);
    expect(identity.left, Tokens.gutter);
    expect(identity.right, 390 - Tokens.gutter);
    expect(tester.getTopLeft(find.text('Safety')).dx, identity.left);
    await tester.ensureVisible(find.text('Sign out'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Call opens Staff and Residents from the gate home', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: GateHomeScreen()));
    await tester.ensureVisible(find.text('Call'));
    await tester.tap(find.text('Call'));
    await tester.pumpAndSettle();
    expect(find.text('Mina'), findsOneWidget);
    expect(find.byTooltip('Dial Mina'), findsOneWidget);

    await tester.tap(find.text('Residents'));
    await tester.pumpAndSettle();
    expect(find.text('Mina'), findsNothing);
    expect(find.byTooltip('Call Arun in Habito'), findsOneWidget);
  });

  test(
    'the gate directory uses actual flats even without a configured layout',
    () {
      final info = SocietyPropertyInfo.fromJson({
        'societyId': 'demo',
        'gateDirectory': [
          {
            'name': 'Tower A',
            'flats': [
              {'id': 'flat-a', 'label': 'A-101'},
            ],
          },
          {
            'name': 'Tower B',
            'flats': [
              {'id': 'flat-b', 'label': 'B-101'},
            ],
          },
        ],
      });

      expect(info.flatsByTower, {
        'Tower A': ['A-101'],
        'Tower B': ['B-101'],
      });
      expect(info.flatIds['B-101'], 'flat-b');
    },
  );

  test('older layout payloads still show configured flat labels', () {
    final info = SocietyPropertyInfo.fromJson({
      'propertyDetails': {
        'towers': [
          {
            'name': 'Tower B',
            'flats': ['B-101'],
          },
        ],
      },
    });

    expect(info.flatsByTower, {
      'Tower B': ['B-101'],
    });
  });

  test('an approval for collection at the gate cannot be used for entry', () {
    final delivery = Delivery.fromJson({
      'id': 'delivery',
      'status': 'APPROVED',
      'leaveAtGate': true,
    });

    expect(delivery.canLeaveAtGate, isTrue);
    expect(delivery.canEnter, isFalse);
  });

  testWidgets(
    'a courier below the first three rows can be selected and submitted',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      DeliverySubmission? submitted;
      await tester.pumpWidget(
        MaterialApp(
          home: RegisterDeliveryScreen(
            flatsByTower: const {
              'Tower A': ['A-101'],
            },
            onSubmit: (value) => submitted = value,
          ),
        ),
      );
      await tester.pump();

      final form = find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.enterText(find.byType(TextField).first, '9876543210');
      await tester.enterText(find.byType(TextField).at(1), 'Sima Roy');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(GridView),
        120,
        scrollable: form,
      );
      await tester.pumpAndSettle();
      final grid = find.byType(GridView);
      final indiaPost = find.text('India Post');
      await tester.scrollUntilVisible(
        indiaPost,
        100,
        scrollable: find.descendant(
          of: grid,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(indiaPost);
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('Select'),
        120,
        scrollable: form,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownMenu<(String, String)>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A-101').hitTestable().last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send for Approval'));

      expect(submitted?.brand.label, 'India Post');
      expect(submitted?.category, DeliveryCategory.document);
      expect(submitted?.flat, 'A-101');
      expect(submitted?.agentName, 'Sima Roy');
      expect(submitted?.agentMobile, '9876543210');
      expect(tester.takeException(), isNull);
    },
  );
}
