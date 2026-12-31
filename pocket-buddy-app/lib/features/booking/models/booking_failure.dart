/// 予約の処理の失敗の種類。[message] は画面に出す案内（RPC のコードは画面に出さない）
enum BookingFailureKind {
  overlap('この時間はほかの予約と重なっています。別の時刻を選んでください。'),
  tooLate('予約の受付は開始の3時間前までです。別の時刻を選んでください。'),
  outOfWindow('予約の受付期間より先の日付です。別の日を選んでください。'),
  slotGone('この時間は予約できなくなりました。もう一度選び直してください。'),
  unavailable('予約を利用できません。ログインし直しても続く場合は、トレーナーに相談してください。'),
  cancelDeadlinePassed('キャンセル期限を過ぎています。トレーナーにチャットで相談してください'),
  sessionChanged('この予約はすでに変更されています。セッション一覧を確認してください。'),

  /// 通信の失敗・時間切れ。サーバーでは予約できている場合がある
  bookingUnconfirmed('通信できず、予約できたか確認できませんでした。'
      'セッション一覧を確認してから、もう一度お試しください。'),

  /// 通信の失敗・時間切れ。サーバーではキャンセルできている場合がある
  cancelUnconfirmed('通信できず、キャンセルできたか確認できませんでした。'
      'セッション一覧を確認してください。'),

  /// 予約設定・空き枠の取得の、通信の失敗・時間切れ
  loadFailed('読み込めませんでした。通信の状態を確認して、もう一度お試しください。'),
  unknown('処理できませんでした。時間をおいてもう一度お試しください。');

  const BookingFailureKind(this.message);

  final String message;
}

/// 予約の処理の失敗。Repository はこの例外だけを投げる
class BookingFailure implements Exception {
  const BookingFailure(this.kind);

  final BookingFailureKind kind;

  String get message => kind.message;

  /// [subject]（「予約できる日」など）の取得の失敗 [error] の案内。
  /// BookingFailure でないもの（担当トレーナーを調べる途中の失敗など）は通信の失敗とみなす
  static String loadMessageOf(Object error, String subject) {
    final kind =
        error is BookingFailure ? error.kind : BookingFailureKind.loadFailed;
    return kind == BookingFailureKind.loadFailed
        ? '$subjectを${kind.message}'
        : kind.message;
  }

  @override
  String toString() => 'BookingFailure(${kind.name})';
}
