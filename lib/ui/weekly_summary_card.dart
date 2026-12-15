import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/statistics.dart';
import 'granin_theme.dart';
import 'labels.dart';

class WeeklySummaryCard extends StatelessWidget {
  const WeeklySummaryCard({
    required this.summary,
    required this.onTap,
    super.key,
  });

  final WeeklySummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final totals = summary.totals;
    final load = summary.roundedLoadPercent;
    final (Color accent, IconData? icon) = switch (load) {
      < 30 => (GraninColors.weeklyLoadLow, PhosphorIconsRegular.batteryLow),
      < 60 => (GraninColors.weeklyLoadBalanced, null),
      < 80 => (GraninColors.weeklyLoadElevated, PhosphorIconsRegular.warning),
      <= 100 => (GraninColors.weeklyLoadHigh, PhosphorIconsRegular.siren),
      _ => (GraninColors.weeklyLoadHigh, PhosphorIconsRegular.prohibit),
    };
    final period = _periodLabel(summary.range);
    final actual = 'Факт · ${durationLabel(totals.actualMinutes)}';
    const loadLabel = 'Нагрузка на неделю';
    const completionLabel = 'Закрыто по плану';
    final credited = durationLabel(totals.roundedCreditedMinutes);
    final completion = totals.roundedCompletionPercent;
    final completionDetail = completion == null
        ? 'Нет плана'
        : 'из ${durationLabel(totals.roundedPlannedMinutes)} · $completion%';
    final overload = load > 100 ? 'На ${load - 100}% выше бюджета' : null;
    return Semantics(
      button: true,
      label: [
        period,
        actual,
        '$loadLabel $load%',
        ?overload,
        '$completionLabel $credited $completionDetail',
      ].join('. '),
      hint: 'Открыть расширенную статистику',
      excludeSemantics: true,
      onTap: onTap,
      child: GraninCard(
        color: GraninColors.forest,
        radius: 20,
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 124),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(period, style: _label)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      actual,
                      textAlign: TextAlign.end,
                      style: _label,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              LayoutBuilder(
                builder: (context, constraints) {
                  final loadMetric = _Metric(
                    label: loadLabel,
                    value: '$load%',
                    fraction: load == 0 ? 0 : summary.loadPercent / 100,
                    accent: accent,
                    icon: icon,
                    detail: overload,
                    detailStyle: body(
                      11,
                      weight: FontWeight.w700,
                      color: accent,
                    ),
                  );
                  final completionMetric = _Metric(
                    label: completionLabel,
                    value: credited,
                    fraction: (totals.completionPercent ?? 0) / 100,
                    accent: GraninColors.lime,
                    detail: completionDetail,
                  );
                  if (constraints.maxWidth <
                      MediaQuery.textScalerOf(context).scale(240)) {
                    return Column(
                      children: [
                        loadMetric,
                        const Divider(
                          height: 24,
                          color: GraninColors.chartBaseline,
                        ),
                        completionMetric,
                      ],
                    );
                  }
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: loadMetric),
                        const VerticalDivider(
                          width: 23,
                          thickness: 1,
                          indent: 4,
                          color: GraninColors.chartBaseline,
                        ),
                        Expanded(child: completionMetric),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final _label = body(
  12,
  weight: FontWeight.w700,
  color: GraninColors.onForest,
).copyWith(height: 1.5);

String _periodLabel(WorkDateRange range) {
  final start = range.start;
  final end = range.end;
  if (start.year != end.year || start.month != end.month) {
    return '${dateLabel(start, end)} — ${dateLabel(end, start)}';
  }
  return '${start.day}–${dateLabel(end, start)}';
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.fraction,
    required this.accent,
    this.icon,
    this.detail,
    this.detailStyle,
  });

  final String label;
  final String value;
  final double fraction;
  final Color accent;
  final IconData? icon;
  final String? detail;
  final TextStyle? detailStyle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: _label),
      const SizedBox(height: 1),
      Row(
        children: [
          Flexible(
            child: Text(
              value,
              style: heading(21, color: accent).copyWith(height: 4 / 3),
            ),
          ),
          if (icon != null) ...[
            const SizedBox(width: 6),
            Icon(icon, size: 19, color: accent),
          ],
        ],
      ),
      const SizedBox(height: 5),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: ColoredBox(
          color: GraninColors.chartBaseline,
          child: SizedBox(
            width: double.infinity,
            height: 7,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: fraction.clamp(0, 1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ),
      ),
      if (detail case final detail?) ...[
        const SizedBox(height: 8),
        Text(detail, style: detailStyle ?? _label.copyWith(height: 5 / 3)),
      ],
    ],
  );
}
