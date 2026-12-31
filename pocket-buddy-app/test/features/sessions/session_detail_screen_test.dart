import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/sessions/models/session_model.dart';
import 'package:pocket_buddy/features/sessions/presentation/screens/session_detail_screen.dart';
import 'package:pocket_buddy/features/sessions/providers/sessions_provider.dart';

import '../booking/booking_test_support.dart';

const _cancelLabel = '予約をキャンセル';
const _passedMessage = 'キャンセル期限を過ぎています。トレーナーにチャットで相談してください';

SessionModel _session({
  DateTime? startAt,
  String status = 'confirmed',
  String? cancelledBy,
  DateTime? cancelledAt,
}) =>
    SessionModel(
      id: 'session-1',
      trainerId: 'trainer-1',
      clientId: 'client-1',
      sessionDate: startAt ?? jst(1, 6, 10),
      durationMinutes: 60,
      status: status,
      sessionType: 'パーソナルトレーニング',
      cancelledBy: cancelledBy,
      cancelledAt: cancelledAt,
      createdAt: testNow,
      updatedAt: testNow,
    );

void main() {
  late FakeBookingRepository repository;
  late List<String> drafts;

  setUp(() {
    repository = FakeBookingRepository();
    drafts = [];
  });

  Future<void> pump(
    WidgetTester tester,
    SessionModel session, {
    DateTime Function()? clock,
  }) =>
      pumpBookingApp(
        tester,
        SessionDetailScreen(session: session, onConsult: drafts.add),
        repository: repository,
        clock: clock,
        overrides: [
          upcomingSessionsProvider.overrideWith((ref) async => [session]),
        ],
      );

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('期限内: 期限とキャンセルを出し、確認してからキャンセルする', (tester) async {
    await pump(tester, _session());
    expect(find.text('1月6日（水）10:00–11:00'), findsOneWidget);
    expect(find.text('1月5日（火）10:00までキャンセルできます'), findsOneWidget);
    expect(find.text(_passedMessage), findsNothing);

    await tap(tester, _cancelLabel);
    expect(find.text('予約をキャンセルしますか？'), findsOneWidget);
    expect(repository.cancelled, isEmpty);

    await tap(tester, 'キャンセルする');
    expect(repository.cancelled, ['session-1']);
    expect(find.text('1月4日（月）にキャンセルしました'), findsOneWidget);
    expect(find.text('60分 · パーソナルトレーニング · キャンセル'), findsOneWidget);
    expect(find.text(_cancelLabel), findsNothing);
  });

  testWidgets('確認で「予約を残す」を選ぶとキャンセルしない', (tester) async {
    await pump(tester, _session());
    await tap(tester, _cancelLabel);
    await tap(tester, '予約を残す');
    expect(repository.cancelled, isEmpty);
    expect(find.text(_cancelLabel), findsOneWidget);
  });

  testWidgets('期限ちょうどはキャンセルできる', (tester) async {
    final deadline = jst(1, 5, 10);
    await pump(tester, _session(), clock: () => deadline);
    expect(find.text(_cancelLabel), findsOneWidget);
  });

  testWidgets('期限後: キャンセルの代わりに、チャットでの相談を出す', (tester) async {
    await pump(tester, _session(startAt: jst(1, 5, 10)));
    expect(find.text(_cancelLabel), findsNothing);
    expect(find.text(_passedMessage), findsOneWidget);

    await tap(tester, 'チャットで相談');
    expect(drafts, ['1月5日(火) 10:00 のセッションについて相談です。']);
  });

  testWidgets('サーバーが期限切れと判定したら、期限後の表示に替える', (tester) async {
    repository.cancelFailure =
        const BookingFailure(BookingFailureKind.cancelDeadlinePassed);
    await pump(tester, _session());
    await tap(tester, _cancelLabel);
    await tap(tester, 'キャンセルする');
    expect(find.text(_passedMessage), findsOneWidget);
    expect(find.text(_cancelLabel), findsNothing);
  });

  testWidgets('そのほかの失敗は日本語の案内を出し、キャンセルを残す', (tester) async {
    repository.cancelFailure =
        const BookingFailure(BookingFailureKind.cancelUnconfirmed);
    await pump(tester, _session());
    await tap(tester, _cancelLabel);
    await tap(tester, 'キャンセルする');
    expect(find.text(BookingFailureKind.cancelUnconfirmed.message),
        findsOneWidget);
    expect(find.text(_cancelLabel), findsOneWidget);
  });

  testWidgets('開始後・完了・キャンセル済みには、キャンセルも期限の案内も出さない', (tester) async {
    for (final session in [
      _session(startAt: jst(1, 4, 11, 30)),
      _session(status: 'completed'),
      _session(
        status: 'cancelled',
        cancelledBy: 'trainer',
        cancelledAt: jst(1, 2, 9),
      ),
    ]) {
      await pump(tester, session);
      expect(find.text(_cancelLabel), findsNothing);
      expect(find.text(_passedMessage), findsNothing);
      expect(find.text('チャットで相談'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
