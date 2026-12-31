/// 開始時刻を選べない理由（get_available_slots の reason）
enum BookingSlotReason {
  booked('予約済'),
  buffer('準備'),
  off('休み'),
  closed('受付終了'),

  /// 知らない値（サーバー側に理由が増えたとき）
  unknown('予約不可');

  const BookingSlotReason(this.label);

  /// 画面に出す理由
  final String label;

  static BookingSlotReason parse(String? value) => switch (value) {
        'booked' => booked,
        'buffer' => buffer,
        'off' => off,
        'closed' => closed,
        _ => unknown,
      };
}

/// 予約の開始時刻の候補（get_available_slots の1行）
class BookingSlot {
  const BookingSlot({
    required this.startAt,
    required this.endAt,
    this.maxSlots = 0,
    this.reason,
  });

  final DateTime startAt;

  /// 1コマ予約したときの終了
  final DateTime endAt;

  /// ここから取れるコマ数（0〜2）
  final int maxSlots;

  /// 選べない理由。予約できるなら null
  final BookingSlotReason? reason;

  bool get isAvailable => reason == null;

  /// 1コマの長さ
  Duration get unit => endAt.difference(startAt);

  /// [count] コマ予約したときの終了
  DateTime endAtFor(int count) => startAt.add(unit * count);

  factory BookingSlot.fromRow(Map<String, dynamic> row) {
    final maxSlots = row['max_slots'] as int;
    final available = row['available'] as bool && maxSlots > 0;
    return BookingSlot(
      startAt: DateTime.parse(row['start_at'] as String).toUtc(),
      endAt: DateTime.parse(row['end_at'] as String).toUtc(),
      maxSlots: maxSlots,
      reason:
          available ? null : BookingSlotReason.parse(row['reason'] as String?),
    );
  }
}

/// カレンダーの1日の状態
enum BookingDayStatus {
  /// 予約できる枠がある
  bookable,

  /// 稼働日だが空きが無い（予約済・準備・受付終了）。選んで理由を見られる
  full,

  /// 休み（枠が無い、またはすべて休み）。選べない
  off;

  static BookingDayStatus of(List<BookingSlot> slots) {
    if (slots.any((slot) => slot.isAvailable)) return bookable;
    if (slots.every((slot) => slot.reason == BookingSlotReason.off)) return off;
    return full;
  }
}
