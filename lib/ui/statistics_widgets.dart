import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/statistics.dart';
import 'granin_theme.dart';
import 'labels.dart';

const _monthAbbreviations = [
  'янв',
  'фев',
  'мар',
  'апр',
  'май',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

const projectScales = StatisticsScale.values;
const overallScales = [
  StatisticsScale.month,
  StatisticsScale.quarter,
  StatisticsScale.year,
];

String scaleLabel(StatisticsScale scale) => switch (scale) {
  StatisticsScale.week => 'Неделя',
  StatisticsScale.month => 'Месяц',
  StatisticsScale.quarter => 'Квартал',
  StatisticsScale.year => 'Год',
};

String statisticsDates(WorkDateRange range, {bool includeYear = false}) {
  final start = range.start;
  final end = range.end;
  if (start == end) {
    final date = dateLabel(start, start);
    return includeYear ? '$date ${start.year}' : date;
  }
  if (start.year != end.year) {
    return '${dateLabel(start, end)} – ${dateLabel(end, start)}';
  }
  final dates = start.month == end.month
      ? '${start.day}–${dateLabel(end, start)}'
      : '${dateLabel(start, end)} – ${dateLabel(end, start)}';
  return includeYear ? '$dates ${end.year}' : dates;
}

String statisticsPeriod(WorkDateRange range, StatisticsScale scale) {
  final start = range.start;
  final end = range.end;
  return switch (scale) {
    StatisticsScale.week => statisticsDates(range),
    StatisticsScale.month => '${monthNames[start.month - 1]} ${start.year}',
    StatisticsScale.quarter =>
      '${monthNames[start.month - 1]} – ${monthNames[end.month - 1].toLowerCase()} ${start.year}',
    StatisticsScale.year => '${start.year} год',
  };
}

String creditedOverPlan(StatisticsTotals totals) =>
    '${durationLabel(totals.roundedCreditedMinutes)} из '
    '${durationLabel(totals.roundedPlannedMinutes)}';

class StatisticsScaleFilter extends StatelessWidget {
  const StatisticsScaleFilter({
    required this.scales,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  final List<StatisticsScale> scales;
  final StatisticsScale selected;
  final ValueChanged<StatisticsScale> onSelect;

  @override
  Widget build(BuildContext context) => Material(
    color: GraninColors.filter,
    borderRadius: BorderRadius.circular(17),
    child: Padding(
      padding: EdgeInsets.all(scales.length == 3 ? 4 : 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = (constraints.maxWidth / (72 * textScale))
              .floor()
              .clamp(1, scales.length);
          final width = constraints.maxWidth / columns;
          return Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final scale in scales)
                SizedBox(
                  width: width,
                  child: Semantics(
                    button: true,
                    selected: scale == selected,
                    child: Material(
                      color: scale == selected
                          ? GraninColors.card
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onSelect(scale),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Center(
                            child: Text(
                              scaleLabel(scale),
                              textAlign: TextAlign.center,
                              style: body(
                                14,
                                weight: scale == selected || scales.length == 3
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: scale == selected || scales.length == 3
                                    ? GraninColors.text
                                    : GraninColors.secondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

/// The plot can scroll independently of the page, preserving 48 dp targets.
class StatisticsChart extends StatelessWidget {
  const StatisticsChart({
    required this.report,
    required this.scale,
    required this.onSelect,
    this.overall = false,
    this.dark = false,
    super.key,
  });

  final StatisticsReport report;
  final StatisticsScale scale;
  final ValueChanged<int> onSelect;
  final bool overall;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final completion = overall && report.lowestBucketIndex != null;
    final totals = report.buckets.map((bucket) => bucket.totals).nonNulls;
    final planned = !overall && totals.any((item) => item.plannedMinutes > 0);
    final largestActual = totals.fold(0, (largest, item) {
      return math.max(largest, item.actualMinutes);
    });
    final largestPlan = planned
        ? totals.fold(0.0, (largest, item) {
            return math.max(largest, item.plannedMinutes);
          })
        : 0.0;
    final largest = math.max(largestPlan, largestActual.toDouble());
    final actualStep = _actualTickStep(largestActual);
    final ticks = completion
        ? 4
        : overall
        ? math.max(1, (largestActual / actualStep).ceil())
        : (dark ? 2 : 0);
    final maximum = completion
        ? 100.0
        : overall
        ? (ticks * actualStep).toDouble()
        : _projectMaximum(largest);
    final labelColor = dark ? GraninColors.chartLabel : GraninColors.secondary;
    final plotHeight = overall ? 115.0 : (dark ? 60.0 : 82.0);
    final chartLabelHeight = MediaQuery.textScalerOf(context).scale(12) * 1.42;
    final paddingTop = chartLabelHeight / 2 + (dark ? 0 : 14);
    final axisText = body(12, color: labelColor);
    final axisValueWidth = overall
        ? math.max(2.5, maximum.round().toString().length * 0.64 + 0.5)
        : 5.6;
    final slotMin = math.max(
      48.0,
      MediaQuery.textScalerOf(context).scale(12) * 3.8,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final axisWidth = ticks == 0
            ? 0.0
            : math.min(
                constraints.maxWidth * 0.24,
                MediaQuery.textScalerOf(context).scale(12) * axisValueWidth,
              );
        final available = constraints.maxWidth - axisWidth;
        final slot = math.max(slotMin, available / report.buckets.length);
        final scrolls = available + 0.01 < slot * report.buckets.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!overall && !dark)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          _ChartKey('Факт', color: GraninColors.chartActual),
                          if (planned)
                            _ChartKey(
                              'Цель',
                              color: GraninColors.icon,
                              line: true,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(
                          durationLabel(maximum.round()),
                          textAlign: TextAlign.end,
                          style: axisText.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (!dark) const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ticks > 0)
                  SizedBox(
                    width: axisWidth - 4,
                    height: plotHeight + chartLabelHeight,
                    child: ExcludeSemantics(
                      child: Stack(
                        children: [
                          for (var tick = 0; tick <= ticks; tick++)
                            Positioned(
                              right: 4,
                              left: 0,
                              top: plotHeight * tick / ticks,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  overall
                                      ? (maximum * (1 - tick / ticks))
                                            .round()
                                            .toString()
                                      : (tick == ticks
                                            ? '0'
                                            : durationLabel(
                                                (maximum * (1 - tick / ticks))
                                                    .round(),
                                              )),
                                  style: axisText,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (ticks > 0) const SizedBox(width: 4),
                Expanded(
                  child: _ChartViewport(
                    scrolls: scrolls,
                    storageKey: PageStorageKey((overall, dark, scale)),
                    child: SizedBox(
                      width: slot * report.buckets.length,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _ChartGrid(
                                  top: paddingTop,
                                  height: plotHeight,
                                  ticks: ticks,
                                  color: dark
                                      ? GraninColors.chartBaseline
                                      : GraninColors.border,
                                ),
                              ),
                            ),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (
                                var index = 0;
                                index < report.buckets.length;
                                index++
                              )
                                _ChartColumn(
                                  bucket: report.buckets[index],
                                  scale: scale,
                                  completion: completion,
                                  overall: overall,
                                  dark: dark,
                                  low: index == report.lowestBucketIndex,
                                  width: slot,
                                  plotHeight: plotHeight,
                                  paddingTop: paddingTop,
                                  maximum: maximum,
                                  labelStyle: axisText,
                                  onTap: report.buckets[index].totals == null
                                      ? null
                                      : () => onSelect(index),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (scrolls)
              Padding(
                padding: EdgeInsets.fromLTRB(ticks == 0 ? 8 : 0, 7, 0, 0),
                child: Text(
                  'Смахните график, чтобы увидеть остальные участки',
                  style: axisText,
                ),
              ),
          ],
        );
      },
    );
  }
}

double _projectMaximum(double largest) {
  if (largest <= 60) return 60;
  final step = largest <= 120 ? 15 : (largest <= 300 ? 30 : 60);
  return (largest / step).ceilToDouble() * step;
}

int _actualTickStep(int maximum) {
  if (maximum == 0) return 25;
  var unit = 1;
  while (maximum > 100 * unit) {
    unit *= 10;
  }
  return 25 * unit;
}

class _ChartViewport extends StatelessWidget {
  const _ChartViewport({
    required this.scrolls,
    required this.storageKey,
    required this.child,
  });

  final bool scrolls;
  final Key storageKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => scrolls
      ? SingleChildScrollView(
          key: storageKey,
          scrollDirection: Axis.horizontal,
          child: child,
        )
      : child;
}

class _ChartGrid extends CustomPainter {
  const _ChartGrid({
    required this.top,
    required this.height,
    required this.ticks,
    required this.color,
  });

  final double top;
  final double height;
  final int ticks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()..color = color;
    if (ticks == 0) {
      canvas.drawLine(
        Offset(0, top + height),
        Offset(size.width, top + height),
        brush,
      );
    } else {
      for (var tick = 0; tick <= ticks; tick++) {
        final y = top + height * tick / ticks;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), brush);
      }
    }
  }

  @override
  bool shouldRepaint(_ChartGrid old) =>
      top != old.top ||
      height != old.height ||
      ticks != old.ticks ||
      color != old.color;
}

class _ChartKey extends StatelessWidget {
  const _ChartKey(this.label, {required this.color, this.line = false});

  final String label;
  final Color color;
  final bool line;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: line ? 12 : 10,
        height: line ? 2 : 8,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 5),
      Flexible(
        child: Text(label, style: body(12, color: GraninColors.secondary)),
      ),
    ],
  );
}

class _ChartColumn extends StatelessWidget {
  const _ChartColumn({
    required this.bucket,
    required this.scale,
    required this.completion,
    required this.overall,
    required this.dark,
    required this.low,
    required this.width,
    required this.plotHeight,
    required this.paddingTop,
    required this.maximum,
    required this.labelStyle,
    required this.onTap,
  });

  final StatisticsBucket bucket;
  final StatisticsScale scale;
  final bool completion;
  final bool overall;
  final bool dark;
  final bool low;
  final double width;
  final double plotHeight;
  final double paddingTop;
  final double maximum;
  final TextStyle labelStyle;
  final VoidCallback? onTap;

  String get _label {
    final start = bucket.range.start;
    final end = bucket.range.end;
    return switch (scale) {
      StatisticsScale.week => weekdays[start.weekday - 1],
      StatisticsScale.month =>
        start == end ? '${start.day}' : '${start.day}–${end.day}',
      StatisticsScale.quarter =>
        '${start.day} ${_monthAbbreviations[start.month - 1]}',
      StatisticsScale.year => _monthAbbreviations[start.month - 1],
    };
  }

  @override
  Widget build(BuildContext context) {
    final totals = bucket.totals;
    final value = completion
        ? totals?.completionPercent
        : totals?.actualMinutes.toDouble();
    final plan = totals?.plannedMinutes ?? 0;
    final label = [
      statisticsDates(bucket.range, includeYear: true),
      if (totals == null) 'Будущий интервал',
      if (totals != null) ...[
        'Факт ${durationLabel(totals.actualMinutes)}',
        if (plan > 0) 'Ориентир ${durationLabel(totals.roundedPlannedMinutes)}',
        if (completion)
          totals.roundedCompletionPercent == null
              ? 'Без цели за интервал'
              : 'Выполнено ${totals.roundedCompletionPercent}%',
        overall ? 'Открыть вклад проектов' : 'Открыть записи проекта',
      ],
    ].join('. ');
    final columnColor = dark
        ? (overall && (!completion || low)
              ? GraninColors.lime
              : GraninColors.chartColumn)
        : GraninColors.chartActual;
    final markColor = dark ? GraninColors.lime : GraninColors.icon;
    final barHeight = value == null ? 0.0 : plotHeight * value / maximum;
    final barWidth = overall ? 23.0 : 16.0;
    final status = completion && totals != null
        ? (value == null ? '—' : (value == 0 ? '0%' : null))
        : null;
    final actualWithoutGoal = status == '—' && totals!.actualMinutes > 0
        ? durationLabel(totals.actualMinutes)
        : null;
    return Semantics(
      container: true,
      button: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: width,
          child: Column(
            children: [
              SizedBox(
                width: width,
                height: plotHeight + paddingTop,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    if (barHeight > 0)
                      Container(
                        width: barWidth,
                        height: barHeight,
                        decoration: BoxDecoration(
                          color: columnColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    if (status != null)
                      Positioned(
                        left: 2,
                        right: 2,
                        bottom: 3,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (actualWithoutGoal != null)
                              Text(
                                actualWithoutGoal,
                                textAlign: TextAlign.center,
                                style: labelStyle,
                              ),
                            Text(
                              status,
                              style: labelStyle.copyWith(
                                color: low ? GraninColors.lime : null,
                                fontWeight: low ? FontWeight.w700 : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (status == '0%')
                      Container(
                        width: barWidth,
                        height: 1.5,
                        color: columnColor,
                      ),
                    if (!overall && plan > 0)
                      Positioned(
                        bottom: plotHeight * plan / maximum,
                        child: Container(
                          width: 24,
                          height: 1.5,
                          decoration: BoxDecoration(
                            color: markColor,
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 5),
              Text(
                _label,
                style: labelStyle,
                textAlign: TextAlign.center,
                maxLines: 2,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
