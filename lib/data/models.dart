import 'dart:math';

/// Civil calendar date. UTC is used only for calendar arithmetic.
final class WorkDate implements Comparable<WorkDate> {
  WorkDate(int year, int month, int day)
    : _date = DateTime.utc(year, month, day) {
    if (year < 1 ||
        year > 9999 ||
        _date.year != year ||
        _date.month != month ||
        _date.day != day) {
      throw ArgumentError('Invalid calendar date');
    }
  }

  factory WorkDate.local(DateTime date) =>
      WorkDate(date.year, date.month, date.day);

  factory WorkDate.parse(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Expected YYYY-MM-DD', value);
    }
    final [year, month, day] = value.split('-').map(int.parse).toList();
    try {
      return WorkDate(year, month, day);
    } on ArgumentError {
      throw FormatException('Invalid calendar date', value);
    }
  }

  final DateTime _date;

  int get year => _date.year;
  int get month => _date.month;
  int get day => _date.day;
  int get weekday => _date.weekday;
  WorkDate get monday => plusDays(DateTime.monday - weekday);
  WorkDate plusDays(int days) =>
      WorkDate.local(_date.add(Duration(days: days)));
  int daysUntil(WorkDate other) => other._date.difference(_date).inDays;

  @override
  int compareTo(WorkDate other) => _date.compareTo(other._date);

  bool isAfter(WorkDate other) => compareTo(other) > 0;
  bool isBefore(WorkDate other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) => other is WorkDate && _date == other._date;

  @override
  int get hashCode => _date.hashCode;

  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
}

enum ClassPeriod { day, week, month, quarter }

final class ProjectClass {
  const ProjectClass(this.period, this.minutes);

  final ClassPeriod period;
  final int minutes;

  String get id => '${period.name}-$minutes';

  static const catalog = [
    ProjectClass(ClassPeriod.day, 10),
    ProjectClass(ClassPeriod.day, 30),
    ProjectClass(ClassPeriod.day, 60),
    ProjectClass(ClassPeriod.day, 90),
    ProjectClass(ClassPeriod.day, 120),
    ProjectClass(ClassPeriod.week, 15),
    ProjectClass(ClassPeriod.week, 30),
    ProjectClass(ClassPeriod.week, 60),
    ProjectClass(ClassPeriod.week, 120),
    ProjectClass(ClassPeriod.week, 270),
    ProjectClass(ClassPeriod.month, 60),
    ProjectClass(ClassPeriod.month, 120),
    ProjectClass(ClassPeriod.month, 180),
    ProjectClass(ClassPeriod.quarter, 60),
    ProjectClass(ClassPeriod.quarter, 120),
  ];

  static ProjectClass? byId(String? id) {
    for (final option in catalog) {
      if (option.id == id) return option;
    }
    return null;
  }
}

final class Project {
  const Project({
    required this.id,
    required this.name,
    this.description,
    this.classId,
    required this.createdOn,
    this.archivedOn,
  });

  final String id;
  final String name;
  final String? description;
  final String? classId;
  final WorkDate createdOn;
  final WorkDate? archivedOn;

  bool get isArchived => archivedOn != null;
  ProjectClass? get projectClass => ProjectClass.byId(classId);
}

final class DayTotal {
  const DayTotal(this.date, this.minutes);

  final WorkDate date;
  final int minutes;
}

enum TimeSource { manual, adjustment, dictation, review }

final class TimeOperation {
  const TimeOperation({
    required this.id,
    required this.projectId,
    required this.date,
    required this.minutes,
    required this.source,
  });

  final String id;
  final String projectId;
  final WorkDate date;
  final int minutes;
  final TimeSource source;
}

final class InboxReport {
  const InboxReport({
    required this.id,
    required this.startedAt,
    required this.localDate,
    required this.timeZoneOffset,
    required this.transcript,
    this.workDate,
    this.minutes,
    this.candidateIds = const [],
    required this.reason,
    this.requestId,
    this.diagnosticsGeneration,
  });

  final String id;
  final DateTime startedAt;
  final WorkDate localDate;
  final Duration timeZoneOffset;
  final String transcript;
  final WorkDate? workDate;
  final int? minutes;
  final List<String> candidateIds;
  final String reason;
  final String? requestId;

  /// Consent captured before recording began. Like the transcript, this only
  /// exists for the lifetime of the in-memory report.
  final String? diagnosticsGeneration;
}

final _random = Random.secure();

String newId() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
