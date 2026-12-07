import 'package:fixmate/app_state.dart';
import 'package:fixmate/pages/technicians.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

Widget availabilityTestApp(AppState state, TechnicianData technician) =>
    ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        home: Scaffold(body: TechnicianAvailability(technician: technician)),
      ),
    );

void main() {
  test('availability requires a fresh online heartbeat', () {
    final now = DateTime.now().toUtc();
    final available = TechnicianData(
      name: 'Technician',
      services: const [],
      region: 'Littoral',
      town: 'Douala',
      rating: 0,
      jobs: 0,
      certified: false,
      imagePath: '',
      isOnline: true,
      isAvailable: true,
      lastSeenAt: now,
    );
    final busy = available.copyWith(isBusy: true);
    final offline = available.copyWith(
      lastSeenAt: now.subtract(const Duration(minutes: 3)),
    );

    expect(available.isCurrentlyAvailable, isTrue);
    expect(busy.isCurrentlyOnline, isTrue);
    expect(busy.isCurrentlyAvailable, isFalse);
    expect(offline.isCurrentlyOnline, isFalse);
  });

  testWidgets('online available is green, busy is red, offline has no light', (
    tester,
  ) async {
    final state = AppState();
    final now = DateTime.now().toUtc();
    TechnicianData technician(bool online, {bool busy = false}) =>
        TechnicianData(
          name: 'Technician',
          services: const [],
          region: 'Littoral',
          town: 'Douala',
          rating: 0,
          jobs: 0,
          certified: false,
          imagePath: '',
          isOnline: online,
          isAvailable: true,
          isBusy: busy,
          lastSeenAt: now,
        );

    await tester.pumpWidget(availabilityTestApp(state, technician(true)));
    expect(find.text('Available now'), findsOneWidget);

    await tester.pumpWidget(
      availabilityTestApp(state, technician(true, busy: true)),
    );
    expect(find.text('Serving a customer'), findsOneWidget);

    await tester.pumpWidget(availabilityTestApp(state, technician(false)));
    expect(find.text('Serving a customer'), findsNothing);
    expect(find.text('Available now'), findsNothing);
  });
}
