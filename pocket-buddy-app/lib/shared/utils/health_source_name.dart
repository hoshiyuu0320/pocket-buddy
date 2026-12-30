import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

/// ヘルスケア連携元の表示名（全画面で共通）。
///
/// 連携元は OS で違う（iOS は HealthKit、Android は Health Connect）。画面ごとに
/// ばらつかないよう、連携元の名前の出し分けはこのファイル1箇所にだけ置く。
///
/// - iOS → 「HealthKit」
/// - Android → 「Health Connect」
/// - それ以外（プレビューの macOS など）→ 「HealthKit」
///
/// 変えるのは画面に出す文字だけ。DB の `source = 'healthkit'` の値や、
/// debugPrint の文言には使わない。
///
/// テストでは `debugDefaultTargetPlatformOverride` で OS を切り替える
/// （`flutter test` の既定は Android）。
String healthSourceName() => defaultTargetPlatform == TargetPlatform.android
    ? 'Health Connect'
    : 'HealthKit';

/// ユーザーが端末で見るヘルスケアアプリの名前（全画面で共通）。
///
/// 「お使いの端末の◯◯」のように、端末のアプリを指すときに使う。iOS の画面に
/// 他 OS の名前を出さないこと（App Store Guideline 2.3.10）。
///
/// - iOS → 「ヘルスケア」（標準アプリの日本語名）
/// - Android → 「Health Connect」
/// - それ以外（プレビューの macOS など）→ 「ヘルスケア」
String healthAppName() => defaultTargetPlatform == TargetPlatform.android
    ? 'Health Connect'
    : 'ヘルスケア';
