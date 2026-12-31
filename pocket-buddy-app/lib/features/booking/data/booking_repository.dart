import 'package:flutter/foundation.dart' show debugPrint;
import 'package:pocket_buddy/features/booking/models/booking_failure.dart';
import 'package:pocket_buddy/features/booking/models/booking_settings.dart';
import 'package:pocket_buddy/features/booking/models/booking_slot.dart';
import 'package:pocket_buddy/features/booking/utils/booking_dates.dart';
import 'package:pocket_buddy/services/supabase_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, SupabaseClient;

/// 予約できた内容（create_booking の戻り値のうち画面で使うもの）
typedef CreatedBooking = ({DateTime startAt, int durationMinutes});

/// キャンセルの記録（cancel_booking の戻り値のうち画面で使うもの）
typedef CancelledBooking = ({String? cancelledBy, DateTime? cancelledAt});

/// クライアント予約の RPC（空き枠・予約・キャンセル）と予約設定の読み取り。
/// 仕様は docs/tasks/2026-12-31-client-booking-rpc-plan.md。
///
/// 失敗はすべて [BookingFailure] にして投げる。
class BookingRepository {
  /// [client] と [timeout] はテスト用（省略時はアプリ共通のクライアントと 20 秒）
  BookingRepository({
    SupabaseClient? client,
    Duration timeout = const Duration(seconds: 20),
  })  : _supabase = client ?? SupabaseService.client,
        _timeout = timeout;

  final SupabaseClient _supabase;
  final Duration _timeout;

  /// [trainerId] の予約設定
  Future<BookingSettings> getSettings(String trainerId) => _guard(
        BookingFailureKind.loadFailed,
        () async {
          final row = await _supabase
              .from('trainers')
              .select(BookingSettings.columns)
              .eq('id', trainerId)
              .maybeSingle()
              .timeout(_timeout);
          if (row == null) {
            throw const BookingFailure(BookingFailureKind.unavailable);
          }
          return BookingSettings.fromRow(trainerId, row);
        },
      );

  /// [date]（JST の暦日）の開始時刻の候補（時刻順）
  Future<List<BookingSlot>> getAvailableSlots({
    required String trainerId,
    required DateTime date,
  }) =>
      _guard(BookingFailureKind.loadFailed, () async {
        final rows = await _rpc('get_available_slots', {
          'p_trainer_id': trainerId,
          'p_date': toIsoDate(date),
        });
        return rows.map(BookingSlot.fromRow).toList();
      });

  /// [startAt] から [slotCount] コマ予約する
  Future<CreatedBooking> createBooking({
    required DateTime startAt,
    required int slotCount,
  }) =>
      _guard(BookingFailureKind.bookingUnconfirmed, () async {
        final row = (await _rpc('create_booking', {
          'p_start_at': startAt.toUtc().toIso8601String(),
          'p_slot_count': slotCount,
        }))
            .single;
        return (
          startAt: DateTime.parse(row['session_date'] as String).toUtc(),
          durationMinutes: row['duration_minutes'] as int,
        );
      });

  /// セッション [sessionId] をキャンセルする
  Future<CancelledBooking> cancelBooking(String sessionId) =>
      _guard(BookingFailureKind.cancelUnconfirmed, () async {
        final row = (await _rpc('cancel_booking', {
          'p_session_id': sessionId,
        }))
            .single;
        final cancelledAt = row['cancelled_at'] as String?;
        return (
          cancelledBy: row['cancelled_by'] as String?,
          cancelledAt:
              cancelledAt == null ? null : DateTime.parse(cancelledAt).toUtc(),
        );
      });

  Future<List<Map<String, dynamic>>> _rpc(
    String function,
    Map<String, dynamic> params,
  ) async {
    final response =
        await _supabase.rpc(function, params: params).timeout(_timeout);
    return List<Map<String, dynamic>>.from(response as List);
  }

  /// [run] の失敗を [BookingFailure] に変える。サーバーの判定ではない失敗
  /// （通信の失敗・時間切れ・読めない応答）は [onNoResponse] にする
  Future<T> _guard<T>(
    BookingFailureKind onNoResponse,
    Future<T> Function() run,
  ) async {
    try {
      return await run();
    } on BookingFailure {
      rethrow;
    } on PostgrestException catch (e) {
      debugPrint('[BookingRepository] ${e.code} ${e.message}');
      throw BookingFailure(_kindOf(e) ?? onNoResponse);
    } catch (e) {
      debugPrint('[BookingRepository] ${e.runtimeType}');
      throw BookingFailure(onNoResponse);
    }
  }

  /// SQLSTATE も PostgREST のコードも無い、HTTP のステータスだけのエラー（中継サーバーの 502 など）
  static final _httpServerError = RegExp(r'^5\d\d$');

  /// サーバーが返したエラーの種類。処理されたか分からない中継のエラーなら null
  static BookingFailureKind? _kindOf(PostgrestException e) =>
      switch (e.message) {
        'SESSION_OVERLAP' => BookingFailureKind.overlap,
        'BOOKING_TOO_LATE' => BookingFailureKind.tooLate,
        'BOOKING_OUT_OF_WINDOW' => BookingFailureKind.outOfWindow,
        'BOOKING_OUTSIDE_HOURS' ||
        'BOOKING_INVALID_START' ||
        'BOOKING_INVALID_SLOT_COUNT' =>
          BookingFailureKind.slotGone,
        'BOOKING_NO_TRAINER' ||
        'BOOKING_FORBIDDEN' =>
          BookingFailureKind.unavailable,
        'BOOKING_CANCEL_DEADLINE_PASSED' =>
          BookingFailureKind.cancelDeadlinePassed,
        'BOOKING_NOT_CANCELLABLE' ||
        'BOOKING_NOT_FOUND' =>
          BookingFailureKind.sessionChanged,
        _ => _httpServerError.hasMatch(e.code ?? '')
            ? null
            : BookingFailureKind.unknown,
      };
}
