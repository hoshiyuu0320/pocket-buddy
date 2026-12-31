import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 画面が「今」を知るための時計。テストでは固定の時刻を返すものに差し替える。
///
/// 1 回の build の中では 1 度だけ呼び、得た値を配る（引き直すと日跨ぎで表示が食い違う）
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
