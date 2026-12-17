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
    await tester.tap(find.text('Daily Help'));
    await tester.pumpAndSettle();

    expect(find.text('Mina Sharma'), findsOneWidget);
    expect(find.text('Cleaning'), findsOneWidget);
    expect(find.byTooltip('Add Daily Help'), findsNothing);
    expect(find.textContaining('Mark present'), findsNothing);

    await tester.tap(find.byTooltip('Choose a date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('8'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(api.submitted, isEmpty);
    expect(find.textContaining('Mark present · '), findsOneWidget);
    await tester.tap(find.byTooltip('Choose a date'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Mark present'));
    await tester.pumpAndSettle();

    expect(api.submitted, [('maid-1', '2026-11-08')]);
    expect(find.textContaining('Present · '), findsOneWidget);
  });

  testWidgets('guards search Daily Help without profile editing controls', (
    tester,
  ) async {
    final api = _MaidApi();
    await tester.pumpWidget(MaterialApp(home: MaidAttendanceScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit'), findsNothing);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tester.enterText(find.byType(TextField), 'absent');
    await tester.pumpAndSettle();
    expect(find.text('No matching Daily Help'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'mina');
    await tester.pumpAndSettle();
    expect(find.text('Mina Sharma'), findsOneWidget);
    expect(api.submitted, isEmpty);
  });
}
