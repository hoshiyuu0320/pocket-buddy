/// 日本時間（JST = UTC+9。夏時間なし）の暦で日付・時刻を扱うための共通関数。
///
/// 戻り値はどれも、JST の年月日・時分を載せた **UTC フラグ付き** の DateTime
/// （端末のタイムゾーンや夏時間の影響を受けない）。表示と暦の計算だけに使い、
/// 時刻としてサーバーに送らないこと。
library;

/// [instant] を JST の年月日・時分で読める値にする
DateTime toJst(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 9));

/// [instant] の JST での日付（0:00）
DateTime jstDateOf(DateTime instant) {
  final jst = toJst(instant);
  return DateTime.utc(jst.year, jst.month, jst.day);
}
