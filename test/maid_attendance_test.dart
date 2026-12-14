import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habitoliving_shared/models/maid.dart';
import 'package:habitoliving_shared/services/api/maids_api.dart';
import 'package:habitoliving_shared/services/api_client.dart';
import 'package:habitolivingguard/screens/guard/gate_home_screen.dart';
import 'package:habitolivingguard/screens/guard/maid_attendance_screen.dart';

class _MaidApi extends MaidsApi {
  _MaidApi() : super.guard(ApiClient.instance);

  final submitted = <(String, String)>[];
  Map<String, List<String>>? propertyChanges;

  @override
  Future<MaidRoster> roster() async => MaidRoster(
    maids: const [
      MaidProfile(
        id: 'maid-1',
        name: 'Mina Sharma',
        workType: 'Cleaning',
        status: 'VERIFIED',
        properties: [MaidProperty('a', 'A-101')],
      ),
    ],
    today: DateTime(2026, 11, 9),
  );

  @override
  Future<bool> markAttendance(String id, String date) async {
    submitted.add((id, date));
    return false;
  }

  @override
  Future<List<MaidProperty>> properties() async => const [
    MaidProperty('a', 'A-101'),
    MaidProperty('b', 'B-201'),
  ];

  @override
  Future<void> updateProperties(
    String id,
    Map<String, List<String>> changes,
  ) async {
    propertyChanges = changes;
  }
}

void main() {
  testWidgets('the gate tile opens the roster and records the selected date', (
    tester,
  ) async {
    final api = _MaidApi();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return GateHomeScreen(
              onMaidAttendance: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MaidAttendanceScreen(api: api),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Daily Help\nAttendance'));
    await tester.pumpAndSettle();

    expect(find.text('Daily Help'), findsOneWidget);
    expect(find.text('Attendance'), findsNothing);
    expect(find.text('Mina Sharma'), findsOneWidget);
    expect(find.text('Cleaning'), findsOneWidget);
    expect(find.byTooltip('Add Daily Help'), findsOneWidget);
    expect(find.text('Mark present'), findsNothing);

    final edit = tester.getCenter(find.byTooltip('Edit properties'));
    final calendar = tester.getCenter(find.byTooltip('Choose a date'));
    expect(calendar.dx, edit.dx);
    expect(calendar.dy, greaterThan(edit.dy));

    await tester.tap(find.text('Choose a date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('8'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(api.submitted, isEmpty);
    expect(find.widgetWithText(FilledButton, 'Mark present'), findsOneWidget);
    await tester.tap(find.text('8 Nov 2026'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark present'));
    await tester.pumpAndSettle();

    expect(api.submitted, [('maid-1', '2026-11-08')]);
    expect(find.text('Present'), findsOneWidget);
  });

  testWidgets('guard edits send only added and removed property IDs', (
    tester,
  ) async {
    final api = _MaidApi();
    await tester.pumpWidget(MaterialApp(home: MaidAttendanceScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit properties'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select properties'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'A-101'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'B-201'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(api.propertyChanges, {
      'addFlatIds': ['b'],
      'removeFlatIds': ['a'],
    });
  });
}
