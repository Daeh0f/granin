import '../data/models.dart';

const weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
const monthNames = [
  'Январь',
  'Февраль',
  'Март',
  'Апрель',
  'Май',
  'Июнь',
  'Июль',
  'Август',
  'Сентябрь',
  'Октябрь',
  'Ноябрь',
  'Декабрь',
];
const monthsInDates = [
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];

String dateLabel(WorkDate date, WorkDate today) {
  final monthAndDay = '${date.day} ${monthsInDates[date.month - 1]}';
  return date.year == today.year ? monthAndDay : '$monthAndDay ${date.year}';
}

String historyDateLabel(WorkDate date, WorkDate today) =>
    '${weekdays[date.weekday - 1]}, ${dateLabel(date, today)}';

String durationLabel(int minutes) {
  final absolute = minutes.abs();
  final hours = absolute ~/ 60;
  final remainder = absolute % 60;
  final value = [
    if (hours != 0) '$hours ч',
    if (remainder != 0 || hours == 0) '$remainder мин',
  ].join(' ');
  return minutes < 0 ? '−$value' : value;
}

String periodLabel(ClassPeriod period) => switch (period) {
  ClassPeriod.day => 'В день',
  ClassPeriod.week => 'В неделю',
  ClassPeriod.month => 'В месяц',
  ClassPeriod.quarter => 'В квартал (3 месяца)',
};

String classLabel(ProjectClass? projectClass) {
  if (projectClass == null) return 'Без класса';
  final period = switch (projectClass.period) {
    ClassPeriod.day => 'в день',
    ClassPeriod.week => 'в неделю',
    ClassPeriod.month => 'в месяц',
    ClassPeriod.quarter => 'в квартал',
  };
  return '${durationLabel(projectClass.minutes)} $period';
}
