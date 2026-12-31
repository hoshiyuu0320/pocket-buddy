import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_buddy/features/booking/data/booking_repository.dart';
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../shared/fake_supabase_rest_server.dart';

const _slotsPath = '/rest/v1/rpc/get_available_slots';
const _createPath = '/rest/v1/rpc/create_booking';
const _cancelPath = '/rest/v1/rpc/cancel_booking';

Matcher _failsWith(BookingFailureKind kind) => throwsA(
      isA<BookingFailure>().having((failure) => failure.kind, 'kind', kind),
    );

void main() {
  late FakeSupabaseRestServer server;
  late SupabaseClient client;
  late BookingRepository repository;

  setUp(() async {
    server = await FakeSupabaseRestServer.start();
    client = server.client();
    repository = BookingRepository(
      client: client,
      timeout: const Duration(milliseconds: 500),
    );
  });

  tearDown(() async {
    await client.dispose();
    await server.close();
  });

  Future<void> create() => repository.createBooking(
        startAt: DateTime.utc(2027, 1, 5, 1),
        slotCount: 2,
      );

  test('getSettings: 担当トレーナーの行から4列を読む', () async {
    server.respond('/rest/v1/trainers', [
      {
        'booking_session_minutes': 50,
        'booking_buffer_minutes': 10,
        'booking_cancel_deadline_hours': 12,
        'booking_window_weeks': 3,
      },
    ]);

    final settings = await repository.getSettings('trainer-1');

    expect(server.requests.single.query['id'], 'eq.trainer-1');
    expect(settings.trainerId, 'trainer-1');
    expect(settings.sessionMinutes, 50);
    expect(settings.bufferMinutes, 10);
    expect(settings.cancelDeadlineHours, 12);
    expect(settings.windowWeeks, 3);
  });

  test('getSettings: 行が読めなければ「利用できません」', () {
    server.respond('/rest/v1/trainers', <Object>[]);
    expect(
      repository.getSettings('trainer-1'),
      _failsWith(BookingFailureKind.unavailable),
    );
  });

  test('getAvailableSlots: 引数の形と、理由の読み取り', () async {
    Map<String, Object?> row(int hour, String? reason, int maxSlots) => {
          'start_at': '2027-01-05T0$hour:00:00+00:00',
          'end_at': '2027-01-05T0${hour + 1}:00:00+00:00',
          'available': reason == null,
          'max_slots': maxSlots,
          'reason': reason,
        };
    server.respond(_slotsPath, [
      row(1, null, 2),
      row(2, 'booked', 0),
      row(3, 'buffer', 0),
      row(4, 'off', 0),
      row(5, 'closed', 0),
      row(6, 'new_reason', 0),
    ]);

    final slots = await repository.getAvailableSlots(
      trainerId: 'trainer-1',
      date: DateTime.utc(2027, 1, 5),
    );

    expect(server.requests.single.body,
        {'p_trainer_id': 'trainer-1', 'p_date': '2027-01-05'});
    expect(slots.first.isAvailable, isTrue);
    expect(slots.first.startAt, DateTime.utc(2027, 1, 5, 1));
    expect(slots.first.endAtFor(2), DateTime.utc(2027, 1, 5, 3));
    expect(
      [for (final slot in slots.skip(1)) slot.reason?.label],
      ['予約済', '準備', '休み', '受付終了', '予約不可'],
    );
  });

  test('createBooking: 開始（UTC）とコマ数だけを送る', () async {
    server.respond(_createPath, [
      {
        'id': 'session-1',
        'session_date': '2027-01-05T01:00:00+00:00',
        'duration_minutes': 120,
      },
    ]);

    final booking = await repository.createBooking(
      startAt: DateTime.utc(2027, 1, 5, 1),
      slotCount: 2,
    );

    expect(server.requests.single.body,
        {'p_start_at': '2027-01-05T01:00:00.000Z', 'p_slot_count': 2});
    expect(booking.startAt, DateTime.utc(2027, 1, 5, 1));
    expect(booking.durationMinutes, 120);
  });

  test('cancelBooking: キャンセルの記録を返す', () async {
    server.respond(_cancelPath, [
      {
        'id': 'session-1',
        'status': 'cancelled',
        'cancelled_by': 'client',
        'cancelled_at': '2027-01-04T03:00:00+00:00',
      },
    ]);

    final result = await repository.cancelBooking('session-1');

    expect(server.requests.single.body, {'p_session_id': 'session-1'});
    expect(result.cancelledBy, 'client');
    expect(result.cancelledAt, DateTime.utc(2027, 1, 4, 3));
  });

  group('RPC のエラーを案内の種類に変える', () {
    const kinds = {
      'SESSION_OVERLAP': BookingFailureKind.overlap,
      'BOOKING_TOO_LATE': BookingFailureKind.tooLate,
      'BOOKING_OUT_OF_WINDOW': BookingFailureKind.outOfWindow,
      'BOOKING_OUTSIDE_HOURS': BookingFailureKind.slotGone,
      'BOOKING_INVALID_START': BookingFailureKind.slotGone,
      'BOOKING_INVALID_SLOT_COUNT': BookingFailureKind.slotGone,
      'BOOKING_NO_TRAINER': BookingFailureKind.unavailable,
      'BOOKING_FORBIDDEN': BookingFailureKind.unavailable,
      'BOOKING_CANCEL_DEADLINE_PASSED': BookingFailureKind.cancelDeadlinePassed,
      'BOOKING_NOT_CANCELLABLE': BookingFailureKind.sessionChanged,
      'BOOKING_NOT_FOUND': BookingFailureKind.sessionChanged,
      'SOMETHING_ELSE': BookingFailureKind.unknown,
    };
    for (final MapEntry(key: code, value: kind) in kinds.entries) {
      test('$code → ${kind.name}', () async {
        server.respond(
          _createPath,
          {'code': 'P0001', 'message': code, 'details': '説明', 'hint': null},
          status: 400,
        );
        await expectLater(create(), _failsWith(kind));
      });
    }

    test('案内にエラーコードを出さない', () {
      for (final kind in BookingFailureKind.values) {
        expect(kind.message, isNot(matches(RegExp('[A-Z]{3,}'))));
      }
    });
  });

  test('応答が無いときは、処理されたか分からない案内にする', () async {
    server
      ..hang(_createPath)
      ..hang(_cancelPath)
      ..hang(_slotsPath);
    await expectLater(
        create(), _failsWith(BookingFailureKind.bookingUnconfirmed));
    await expectLater(repository.cancelBooking('session-1'),
        _failsWith(BookingFailureKind.cancelUnconfirmed));
    await expectLater(
      repository.getAvailableSlots(
          trainerId: 'trainer-1', date: DateTime.utc(2027, 1, 5)),
      _failsWith(BookingFailureKind.loadFailed),
    );
  });
}
