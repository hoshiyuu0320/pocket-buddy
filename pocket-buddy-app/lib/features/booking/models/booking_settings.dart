/// 担当トレーナーの予約設定（trainers の4列）
class BookingSettings {
  const BookingSettings({
    required this.trainerId,
    required this.sessionMinutes,
    required this.bufferMinutes,
    required this.cancelDeadlineHours,
    required this.windowWeeks,
  });

  final String trainerId;

  /// 1コマの長さ（分）
  final int sessionMinutes;

  /// 前後の準備の時間（分）
  final int bufferMinutes;

  /// キャンセルの期限（開始の何時間前まで）
  final int cancelDeadlineHours;

  /// 予約を受け付ける期間（週）
  final int windowWeeks;

  /// trainers から読む列
  static const columns = 'booking_session_minutes, booking_buffer_minutes, '
      'booking_cancel_deadline_hours, booking_window_weeks';

  factory BookingSettings.fromRow(String trainerId, Map<String, dynamic> row) =>
      BookingSettings(
        trainerId: trainerId,
        sessionMinutes: row['booking_session_minutes'] as int,
        bufferMinutes: row['booking_buffer_minutes'] as int,
        cancelDeadlineHours: row['booking_cancel_deadline_hours'] as int,
        windowWeeks: row['booking_window_weeks'] as int,
      );
}
