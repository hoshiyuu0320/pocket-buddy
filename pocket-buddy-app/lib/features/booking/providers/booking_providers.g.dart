// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'booking_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

String _$bookingRepositoryHash() => r'bbffa9f3db45aa27925e42f8d9aa9a93a64eac2d';

/// See also [bookingRepository].
@ProviderFor(bookingRepository)
final bookingRepositoryProvider =
    AutoDisposeProvider<BookingRepository>.internal(
  bookingRepository,
  name: r'bookingRepositoryProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$bookingRepositoryHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef BookingRepositoryRef = AutoDisposeProviderRef<BookingRepository>;
String _$bookingSettingsHash() => r'd73ebc76edc0320802c4b5184e63a83e06489040';

/// 担当トレーナーの予約設定。取得できなければ例外（null にしない）
///
/// Copied from [bookingSettings].
@ProviderFor(bookingSettings)
final bookingSettingsProvider =
    AutoDisposeFutureProvider<BookingSettings>.internal(
  bookingSettings,
  name: r'bookingSettingsProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$bookingSettingsHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef BookingSettingsRef = AutoDisposeFutureProviderRef<BookingSettings>;
String _$bookingDaySlotsHash() => r'b0754dea4f8843b40aa63911c3238debd006a604';

/// Copied from Dart SDK
class _SystemHash {
  _SystemHash._();

  static int combine(int hash, int value) {
    // ignore: parameter_assignments
    hash = 0x1fffffff & (hash + value);
    // ignore: parameter_assignments
    hash = 0x1fffffff & (hash + ((0x0007ffff & hash) << 10));
    return hash ^ (hash >> 6);
  }

  static int finish(int hash) {
    // ignore: parameter_assignments
    hash = 0x1fffffff & (hash + ((0x03ffffff & hash) << 3));
    // ignore: parameter_assignments
    hash = hash ^ (hash >> 11);
    return 0x1fffffff & (hash + ((0x00003fff & hash) << 15));
  }
}

/// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
/// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
///
/// Copied from [bookingDaySlots].
@ProviderFor(bookingDaySlots)
const bookingDaySlotsProvider = BookingDaySlotsFamily();

/// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
/// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
///
/// Copied from [bookingDaySlots].
class BookingDaySlotsFamily extends Family<AsyncValue<List<BookingSlot>>> {
  /// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
  /// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
  ///
  /// Copied from [bookingDaySlots].
  const BookingDaySlotsFamily();

  /// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
  /// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
  ///
  /// Copied from [bookingDaySlots].
  BookingDaySlotsProvider call({
    required String trainerId,
    required DateTime date,
  }) {
    return BookingDaySlotsProvider(
      trainerId: trainerId,
      date: date,
    );
  }

  @override
  BookingDaySlotsProvider getProviderOverride(
    covariant BookingDaySlotsProvider provider,
  ) {
    return call(
      trainerId: provider.trainerId,
      date: provider.date,
    );
  }

  static const Iterable<ProviderOrFamily>? _dependencies = null;

  @override
  Iterable<ProviderOrFamily>? get dependencies => _dependencies;

  static const Iterable<ProviderOrFamily>? _allTransitiveDependencies = null;

  @override
  Iterable<ProviderOrFamily>? get allTransitiveDependencies =>
      _allTransitiveDependencies;

  @override
  String? get name => r'bookingDaySlotsProvider';
}

/// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
/// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
///
/// Copied from [bookingDaySlots].
class BookingDaySlotsProvider
    extends AutoDisposeFutureProvider<List<BookingSlot>> {
  /// [date]（JST の暦日）の開始時刻の候補。日付ごとに別の値なので、
  /// 日付を切り替えたあとに届いた前の日の応答が、今の日の表示を上書きすることはない
  ///
  /// Copied from [bookingDaySlots].
  BookingDaySlotsProvider({
    required String trainerId,
    required DateTime date,
  }) : this._internal(
          (ref) => bookingDaySlots(
            ref as BookingDaySlotsRef,
            trainerId: trainerId,
            date: date,
          ),
          from: bookingDaySlotsProvider,
          name: r'bookingDaySlotsProvider',
          debugGetCreateSourceHash:
              const bool.fromEnvironment('dart.vm.product')
                  ? null
                  : _$bookingDaySlotsHash,
          dependencies: BookingDaySlotsFamily._dependencies,
          allTransitiveDependencies:
              BookingDaySlotsFamily._allTransitiveDependencies,
          trainerId: trainerId,
          date: date,
        );

  BookingDaySlotsProvider._internal(
    super._createNotifier, {
    required super.name,
    required super.dependencies,
    required super.allTransitiveDependencies,
    required super.debugGetCreateSourceHash,
    required super.from,
    required this.trainerId,
    required this.date,
  }) : super.internal();

  final String trainerId;
  final DateTime date;

  @override
  Override overrideWith(
    FutureOr<List<BookingSlot>> Function(BookingDaySlotsRef provider) create,
  ) {
    return ProviderOverride(
      origin: this,
      override: BookingDaySlotsProvider._internal(
        (ref) => create(ref as BookingDaySlotsRef),
        from: from,
        name: null,
        dependencies: null,
        allTransitiveDependencies: null,
        debugGetCreateSourceHash: null,
        trainerId: trainerId,
        date: date,
      ),
    );
  }

  @override
  AutoDisposeFutureProviderElement<List<BookingSlot>> createElement() {
    return _BookingDaySlotsProviderElement(this);
  }

  @override
  bool operator ==(Object other) {
    return other is BookingDaySlotsProvider &&
        other.trainerId == trainerId &&
        other.date == date;
  }

  @override
  int get hashCode {
    var hash = _SystemHash.combine(0, runtimeType.hashCode);
    hash = _SystemHash.combine(hash, trainerId.hashCode);
    hash = _SystemHash.combine(hash, date.hashCode);

    return _SystemHash.finish(hash);
  }
}

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
mixin BookingDaySlotsRef on AutoDisposeFutureProviderRef<List<BookingSlot>> {
  /// The parameter `trainerId` of this provider.
  String get trainerId;

  /// The parameter `date` of this provider.
  DateTime get date;
}

class _BookingDaySlotsProviderElement
    extends AutoDisposeFutureProviderElement<List<BookingSlot>>
    with BookingDaySlotsRef {
  _BookingDaySlotsProviderElement(super.provider);

  @override
  String get trainerId => (origin as BookingDaySlotsProvider).trainerId;
  @override
  DateTime get date => (origin as BookingDaySlotsProvider).date;
}

String _$bookingMonthSlotsHash() => r'f19d278aafae9f05b2a513c4586d6a85bcb4f07d';

/// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
///
/// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
/// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
///
/// Copied from [bookingMonthSlots].
@ProviderFor(bookingMonthSlots)
const bookingMonthSlotsProvider = BookingMonthSlotsFamily();

/// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
///
/// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
/// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
///
/// Copied from [bookingMonthSlots].
class BookingMonthSlotsFamily
    extends Family<AsyncValue<Map<DateTime, List<BookingSlot>>>> {
  /// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
  ///
  /// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
  /// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
  ///
  /// Copied from [bookingMonthSlots].
  const BookingMonthSlotsFamily();

  /// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
  ///
  /// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
  /// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
  ///
  /// Copied from [bookingMonthSlots].
  BookingMonthSlotsProvider call({
    required String trainerId,
    required DateTime firstDate,
    required DateTime lastDate,
  }) {
    return BookingMonthSlotsProvider(
      trainerId: trainerId,
      firstDate: firstDate,
      lastDate: lastDate,
    );
  }

  @override
  BookingMonthSlotsProvider getProviderOverride(
    covariant BookingMonthSlotsProvider provider,
  ) {
    return call(
      trainerId: provider.trainerId,
      firstDate: provider.firstDate,
      lastDate: provider.lastDate,
    );
  }

  static const Iterable<ProviderOrFamily>? _dependencies = null;

  @override
  Iterable<ProviderOrFamily>? get dependencies => _dependencies;

  static const Iterable<ProviderOrFamily>? _allTransitiveDependencies = null;

  @override
  Iterable<ProviderOrFamily>? get allTransitiveDependencies =>
      _allTransitiveDependencies;

  @override
  String? get name => r'bookingMonthSlotsProvider';
}

/// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
///
/// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
/// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
///
/// Copied from [bookingMonthSlots].
class BookingMonthSlotsProvider
    extends AutoDisposeFutureProvider<Map<DateTime, List<BookingSlot>>> {
  /// [firstDate]〜[lastDate]（両端を含む JST の暦日。1か月以内）の、日ごとの開始時刻の候補。
  ///
  /// 稼働の計算をアプリに二重に持たないため、日ごとに get_available_slots を呼ぶ。
  /// 1日でも失敗したら全体を失敗にし、月を切り替えたら残りは投げない
  ///
  /// Copied from [bookingMonthSlots].
  BookingMonthSlotsProvider({
    required String trainerId,
    required DateTime firstDate,
    required DateTime lastDate,
  }) : this._internal(
          (ref) => bookingMonthSlots(
            ref as BookingMonthSlotsRef,
            trainerId: trainerId,
            firstDate: firstDate,
            lastDate: lastDate,
          ),
          from: bookingMonthSlotsProvider,
          name: r'bookingMonthSlotsProvider',
          debugGetCreateSourceHash:
              const bool.fromEnvironment('dart.vm.product')
                  ? null
                  : _$bookingMonthSlotsHash,
          dependencies: BookingMonthSlotsFamily._dependencies,
          allTransitiveDependencies:
              BookingMonthSlotsFamily._allTransitiveDependencies,
          trainerId: trainerId,
          firstDate: firstDate,
          lastDate: lastDate,
        );

  BookingMonthSlotsProvider._internal(
    super._createNotifier, {
    required super.name,
    required super.dependencies,
    required super.allTransitiveDependencies,
    required super.debugGetCreateSourceHash,
    required super.from,
    required this.trainerId,
    required this.firstDate,
    required this.lastDate,
  }) : super.internal();

  final String trainerId;
  final DateTime firstDate;
  final DateTime lastDate;

  @override
  Override overrideWith(
    FutureOr<Map<DateTime, List<BookingSlot>>> Function(
            BookingMonthSlotsRef provider)
        create,
  ) {
    return ProviderOverride(
      origin: this,
      override: BookingMonthSlotsProvider._internal(
        (ref) => create(ref as BookingMonthSlotsRef),
        from: from,
        name: null,
        dependencies: null,
        allTransitiveDependencies: null,
        debugGetCreateSourceHash: null,
        trainerId: trainerId,
        firstDate: firstDate,
        lastDate: lastDate,
      ),
    );
  }

  @override
  AutoDisposeFutureProviderElement<Map<DateTime, List<BookingSlot>>>
      createElement() {
    return _BookingMonthSlotsProviderElement(this);
  }

  @override
  bool operator ==(Object other) {
    return other is BookingMonthSlotsProvider &&
        other.trainerId == trainerId &&
        other.firstDate == firstDate &&
        other.lastDate == lastDate;
  }

  @override
  int get hashCode {
    var hash = _SystemHash.combine(0, runtimeType.hashCode);
    hash = _SystemHash.combine(hash, trainerId.hashCode);
    hash = _SystemHash.combine(hash, firstDate.hashCode);
    hash = _SystemHash.combine(hash, lastDate.hashCode);

    return _SystemHash.finish(hash);
  }
}

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
mixin BookingMonthSlotsRef
    on AutoDisposeFutureProviderRef<Map<DateTime, List<BookingSlot>>> {
  /// The parameter `trainerId` of this provider.
  String get trainerId;

  /// The parameter `firstDate` of this provider.
  DateTime get firstDate;

  /// The parameter `lastDate` of this provider.
  DateTime get lastDate;
}

class _BookingMonthSlotsProviderElement
    extends AutoDisposeFutureProviderElement<Map<DateTime, List<BookingSlot>>>
    with BookingMonthSlotsRef {
  _BookingMonthSlotsProviderElement(super.provider);

  @override
  String get trainerId => (origin as BookingMonthSlotsProvider).trainerId;
  @override
  DateTime get firstDate => (origin as BookingMonthSlotsProvider).firstDate;
  @override
  DateTime get lastDate => (origin as BookingMonthSlotsProvider).lastDate;
}
// ignore_for_file: type=lint
// ignore_for_file: subtype_of_sealed_class, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member, deprecated_member_use_from_same_package
