import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/presentation/screens/booking_screen.dart';
import 'package:pocket_buddy/features/sessions/providers/sessions_provider.dart';
import 'package:pocket_buddy/shared/widgets/fc/fc.dart';

import 'booking_test_support.dart';

const _submitLabel = 'この内容で予約する';

void main() {
  late FakeBookingRepository repository;

  // 5日: 空きあり / 6日: 予約済だけ / ほか: 休み / 18日が受付の最終日
  setUp(() {
    repository = FakeBookingRepository()
      ..slots[DateTime.utc(2027, 1, 5)] = [
        openSlot(jst(1, 5, 10)),
        openSlot(jst(1, 5, 11), maxSlots: 1),
        closedSlot(jst(1, 5, 12), BookingSlotReason.booked),
        closedSlot(jst(1, 5, 13), BookingSlotReason.buffer),
        closedSlot(jst(1, 5, 14), BookingSlotReason.off),
        closedSlot(jst(1, 5, 15), BookingSlotReason.closed),
        openSlot(jst(1, 5, 16)),
      ]
      ..slots[DateTime.utc(2027, 1, 6)] = [
        closedSlot(jst(1, 6, 10), BookingSlotReason.booked),
      ];
  });

  Finder day(int day) => find.byKey(ValueKey(DateTime.utc(2027, 1, day)));
  Finder time(DateTime startAt) => find.byKey(ValueKey(startAt));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> pump(WidgetTester tester) => pumpBookingApp(
        tester,
        const BookingScreen(),
        repository: repository,
      );

  testWidgets('空きのある日にだけ ● が付き、受付期間の日だけを問い合わせる', (tester) async {
    await pump(tester);

    Finder dotIn(int d) =>
        find.descendant(of: day(d), matching: find.byType(FcDot));
    expect(dotIn(5), findsOneWidget);
    expect(dotIn(6), findsNothing);
    expect(dotIn(7), findsNothing);
    expect(repository.slotRequests,
        [for (var d = 4; d <= 18; d++) DateTime.utc(2027, 1, d)]);
  });

  testWidgets('過ぎた日・休み・受付期間外は選べず、満席の日は理由を見られる', (tester) async {
    await pump(tester);

    for (final d in [3, 7, 19]) {
      await tester.tap(day(d), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('開始時刻'), findsNothing, reason: '$d日');
    }
    await tap(tester, day(6));
    expect(find.text('開始時刻'), findsOneWidget);
    expect(find.text('× 10:00'), findsOneWidget);
    expect(find.text('予約済'), findsOneWidget);
  });

  testWidgets('予約できない時刻は × と理由を出し、選べない', (tester) async {
    await pump(tester);
    await tap(tester, day(5));

    for (final (hour, reason) in [
      (12, '予約済'),
      (13, '準備'),
      (14, '休み'),
      (15, '受付終了'),
    ]) {
      expect(find.text('× $hour:00'), findsOneWidget);
      expect(find.text(reason), findsOneWidget);
      await tester.tap(time(jst(1, 5, hour)), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('コマ数'), findsNothing);
      expect(find.text(_submitLabel), findsNothing);
    }
  });

  testWidgets('2コマを選んで確定すると、完了表示になり一覧を取り直す', (tester) async {
    var upcomingLoads = 0;
    await pumpBookingApp(
      tester,
      // 一覧を見ている画面が下にある状態にする
      Stack(
        children: [
          Consumer(
            builder: (context, ref, _) {
              ref.watch(upcomingSessionsProvider);
              return const SizedBox.shrink();
            },
          ),
          const BookingScreen(),
        ],
      ),
      repository: repository,
      overrides: [
        upcomingSessionsProvider.overrideWith((ref) async {
          upcomingLoads++;
          return const [];
        }),
      ],
    );
    final before = upcomingLoads;

    await tap(tester, day(5));
    await tap(tester, time(jst(1, 5, 16)));
    expect(find.text('1月5日（火）16:00–17:00'), findsOneWidget);
    expect(find.text('1コマ・60分'), findsOneWidget);
    expect(find.text('1月4日（月）16:00までキャンセルできます'), findsOneWidget);

    await tap(tester, find.text('2コマ（120分）'));
    expect(find.text('1月5日（火）16:00–18:00'), findsOneWidget);
    expect(find.text('2コマ・120分'), findsOneWidget);

    await tap(tester, find.text(_submitLabel));
    expect(repository.created, [(startAt: jst(1, 5, 16), slotCount: 2)]);
    expect(find.text('予約しました'), findsOneWidget);
    expect(find.text('1月5日（火）16:00–18:00'), findsOneWidget);
    expect(upcomingLoads, greaterThan(before));
  });

  testWidgets('max_slots が 1 なら 2コマは選べない', (tester) async {
    await pump(tester);
    await tap(tester, day(5));
    await tap(tester, time(jst(1, 5, 11)));

    expect(find.text('この時刻からは1コマまでです'), findsOneWidget);
    await tester.tap(find.text('2コマ（120分）'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('1コマ・60分'), findsOneWidget);
  });

  testWidgets('期限をすでに過ぎた枠は、キャンセルできないと先に伝える', (tester) async {
    await pump(tester);
    await tap(tester, day(5));
    await tap(tester, time(jst(1, 5, 10)));
    expect(find.text('この予約はアプリからキャンセルできません'), findsOneWidget);
  });

  testWidgets('時刻・日付を選び直すと、コマ数と確認バーを初期に戻す', (tester) async {
    await pump(tester);
    await tap(tester, day(5));
    await tap(tester, time(jst(1, 5, 16)));
    await tap(tester, find.text('2コマ（120分）'));
    await tap(tester, time(jst(1, 5, 10)));
    expect(find.text('1コマ・60分'), findsOneWidget);

    await tap(tester, day(6));
    expect(find.text('コマ数'), findsNothing);
    expect(find.text(_submitLabel), findsNothing);
  });

  testWidgets('二重予約: 日本語の案内を出し、その日の空き枠を取り直して選択を外す', (tester) async {
    repository.createFailure = const BookingFailure(BookingFailureKind.overlap);
    await pump(tester);
    await tap(tester, day(5));
    await tap(tester, time(jst(1, 5, 16)));
    repository.slotRequests.clear();
    repository.slots[DateTime.utc(2027, 1, 5)] = [
      closedSlot(jst(1, 5, 16), BookingSlotReason.booked),
    ];

    await tap(tester, find.text(_submitLabel));

    expect(find.text('この時間はほかの予約と重なっています。別の時刻を選んでください。'), findsOneWidget);
    expect(repository.slotRequests, [DateTime.utc(2027, 1, 5)]);
    expect(find.text('× 16:00'), findsOneWidget);
    expect(find.text(_submitLabel), findsNothing);
    expect(find.text('予約しました'), findsNothing);
  });

  testWidgets('送信中は二重に送らない', (tester) async {
    final gate = repository.createGate = Completer<void>();
    await pump(tester);
    await tap(tester, day(5));
    await tap(tester, time(jst(1, 5, 16)));

    await tester.tap(find.text(_submitLabel));
    await tester.pump();
    expect(find.text('予約しています…'), findsOneWidget);
    await tester.tap(find.text('予約しています…'), warnIfMissed: false);
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    expect(repository.created, hasLength(1));
    expect(find.text('予約しました'), findsOneWidget);
  });

  testWidgets('空き枠の取得に失敗したら案内を出し、再試行で直る', (tester) async {
    repository.slotsFailure =
        const BookingFailure(BookingFailureKind.loadFailed);
    await pump(tester);
    expect(find.textContaining('予約できる日を読み込めませんでした'), findsOneWidget);

    repository.slotsFailure = null;
    await tap(tester, find.text('再試行'));
    expect(find.textContaining('読み込めませんでした'), findsNothing);
    expect(find.descendant(of: day(5), matching: find.byType(FcDot)),
        findsOneWidget);
  });

  testWidgets('受付期間が翌月にかかるときだけ、次の月へ進める', (tester) async {
    await pumpBookingApp(
      tester,
      const BookingScreen(),
      repository: repository,
      settings: testSettings(weeks: 4), // 2月1日まで
    );
    await tap(tester, find.bySemanticsLabel('次の月'));
    expect(find.text('2月'), findsOneWidget);
    expect(find.text('2月は予約できる日がありません。トレーナーにチャットで相談してください。'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('次の月'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('2月'), findsOneWidget);
  });

  testWidgets('320幅・文字 2.0 倍でも崩れない', (tester) async {
    await pumpBookingApp(
      tester,
      const BookingScreen(),
      repository: repository,
      textScale: 2,
      size: const Size(320, 640),
    );
    await tester.ensureVisible(day(5));
    await tap(tester, day(5));
    await tester.ensureVisible(time(jst(1, 5, 16)));
    await tester.pumpAndSettle();
    await tap(tester, time(jst(1, 5, 16)));
    expect(find.text(_submitLabel).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
