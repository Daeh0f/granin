import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import '../data/statistics.dart';
import 'granin_theme.dart';
import 'labels.dart';

class TimeCalendar extends StatefulWidget {
  const TimeCalendar({
    required this.projectName,
    required this.today,
    this.range,
    super.key,
  });

  final String projectName;
  final WorkDate today;
  final WorkDateRange? range;

  @override
  State<TimeCalendar> createState() => _TimeCalendarState();
}

class _TimeCalendarState extends State<TimeCalendar> {
  WorkDate get _lastDate => widget.range?.end ?? widget.today;
  late DateTime _month = DateTime.utc(_lastDate.year, _lastDate.month);

  void _moveMonth(int offset) {
    setState(() => _month = DateTime.utc(_month.year, _month.month + offset));
  }

  @override
  Widget build(BuildContext context) {
    final firstColumn = _month.weekday - DateTime.monday;
    final daysInMonth = DateTime.utc(_month.year, _month.month + 1, 0).day;
    final firstDate = widget.range?.start;
    final firstMonth =
        _month.year == (firstDate?.year ?? 1) &&
        _month.month == (firstDate?.month ?? 1);
    final lastMonth =
        _month.year == _lastDate.year && _month.month == _lastDate.month;
    return GraninPage(
      child: Column(
        children: [
          const ScreenHeader('Выбрать дату'),
          Expanded(
            child: ListView(
              padding: graninGutter.add(
                const EdgeInsets.only(top: 12, bottom: 16),
              ),
              children: [
                Text(
                  widget.projectName,
                  style: body(
                    15,
                    weight: FontWeight.w700,
                    color: GraninColors.secondary,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    GraninIconButton(
                      label: 'Предыдущий месяц',
                      icon: PhosphorIconsRegular.caretLeft,
                      onPressed: firstMonth ? null : () => _moveMonth(-1),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          '${monthNames[_month.month - 1]} ${_month.year}',
                          style: heading(20),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GraninIconButton(
                      label: 'Следующий месяц',
                      icon: PhosphorIconsRegular.caretRight,
                      onPressed: lastMonth ? null : () => _moveMonth(1),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                GraninCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: weekdays
                            .map(
                              (label) => Expanded(
                                child: Center(
                                  child: Text(
                                    label,
                                    style: body(
                                      12,
                                      weight: FontWeight.w700,
                                      color: GraninColors.secondary,
                                    ),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 8),
                      for (
                        int firstCell = 0;
                        firstCell < firstColumn + daysInMonth;
                        firstCell += 7
                      )
                        Row(
                          children: List.generate(7, (index) {
                            final day = firstCell + index - firstColumn + 1;
                            return Expanded(
                              child: day < 1 || day > daysInMonth
                                  ? const SizedBox(height: 48)
                                  : _dateButton(
                                      WorkDate(_month.year, _month.month, day),
                                    ),
                            );
                          }),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateButton(WorkDate date) {
    final first = widget.range?.start;
    final selectable =
        !date.isAfter(widget.today) &&
        !date.isAfter(_lastDate) &&
        (first == null || !date.isBefore(first));
    final today = date == widget.today;
    return Semantics(
      label: '${dateLabel(date, widget.today)}${today ? ', сегодня' : ''}',
      button: true,
      enabled: selectable,
      excludeSemantics: true,
      onTap: selectable ? () => Navigator.pop(context, date) : null,
      child: TextButton(
        key: ValueKey(date.toString()),
        onPressed: selectable ? () => Navigator.pop(context, date) : null,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(vertical: 8),
          backgroundColor: today ? GraninColors.monogram : null,
          foregroundColor: GraninColors.text,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: body(16, weight: FontWeight.w700),
        ),
        child: Text('${date.day}'),
      ),
    );
  }
}

class TimeEditor extends StatefulWidget {
  const TimeEditor({
    required this.store,
    required this.project,
    required this.day,
    required this.add,
    required this.generation,
    super.key,
  });

  final GraninStore store;
  final Project project;
  final DayTotal day;
  final bool add;
  final int generation;

  @override
  State<TimeEditor> createState() => _TimeEditorState();
}

class _TimeEditorState extends State<TimeEditor> {
  final String _operationId = newId();
  late int _original = widget.day.minutes;
  int _delta = 0;
  bool _busy = false;

  int get _total => _original + _delta;

  Future<void> _confirm() async {
    if (_busy || _delta == 0) return;
    setState(() => _busy = true);
    try {
      await widget.store.recordTime(
        TimeOperation(
          id: _operationId,
          projectId: widget.project.id,
          date: widget.day.date,
          minutes: _delta,
          source: widget.add ? TimeSource.manual : TimeSource.adjustment,
        ),
        expectedMinutes: widget.add ? null : _original,
        generation: widget.generation,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on StaleStoreOperation {
      if (mounted) Navigator.of(context).pop();
    } on TimeConflict catch (error) {
      if (!mounted) return;
      setState(() {
        _original = error.currentMinutes;
        _delta = 0;
      });
      showSaveError(
        context,
        'Время за этот день изменилось. Проверьте итог и внесите правку заново.',
      );
    } on ProjectUnavailable {
      if (mounted) showSaveError(context, 'Активная амбиция больше недоступна.');
    } catch (_) {
      if (mounted) showSaveError(context, 'Не удалось записать время.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final add = widget.add;
    final subtractFrom = add ? _delta : _total;
    final formattedDelta =
        '${!add && _delta > 0 ? '+' : ''}${durationLabel(_delta)}';
    return GraninPage(
      canPop: !_busy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenHeader(add ? 'Добавить время' : 'Изменить время'),
          Expanded(
            child: ListView(
              padding: graninGutter.add(
                const EdgeInsets.only(top: 8, bottom: 12),
              ),
              children: [
                Text(
                  widget.project.name,
                  style: body(
                    15,
                    weight: FontWeight.w700,
                    color: GraninColors.secondary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  historyDateLabel(widget.day.date, widget.store.today),
                  style: heading(23),
                ),
                const SizedBox(height: 26),
                GraninCard(
                  radius: 18,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          add ? 'Уже учтено' : 'Учтено до правки',
                          style: body(
                            14,
                            weight: FontWeight.w700,
                            color: GraninColors.secondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          durationLabel(_original),
                          textAlign: TextAlign.right,
                          style: body(18, weight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                GraninCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        add ? 'Добавляемое время' : 'Корректировка',
                        style: body(
                          14,
                          weight: FontWeight.w700,
                          color: GraninColors.secondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          _StepButton(
                            '−5 мин',
                            onPressed: !_busy && subtractFrom > 0
                                ? () => setState(
                                    () => _delta -= min(5, subtractFrom),
                                  )
                                : null,
                          ),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                formattedDelta,
                                style: heading(22),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                          _StepButton(
                            '+5 мин',
                            onPressed: _busy
                                ? null
                                : () => setState(() => _delta += 5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                GraninCard(
                  color: GraninColors.forest,
                  radius: 20,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Итог за день',
                        style: body(
                          14,
                          weight: FontWeight.w700,
                          color: GraninColors.onForest,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        durationLabel(_total),
                        style: heading(31, color: GraninColors.lime),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: graninGutter.add(const EdgeInsets.only(top: 8, bottom: 4)),
            child: GraninButton(
              'Подтвердить',
              onPressed: _busy || _delta == 0 ? null : _confirm,
            ),
          ),
          Padding(
            padding: graninGutter,
            child: TextButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
              child: Text(
                'Отмена',
                style: body(
                  15,
                  weight: FontWeight.w700,
                  color: GraninColors.forest,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton(this.label, {required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Flexible(
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 56),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        backgroundColor: GraninColors.filter,
        foregroundColor: GraninColors.forest,
        disabledBackgroundColor: GraninColors.border,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: body(18, weight: FontWeight.w700),
      ),
      child: Text(label, textAlign: TextAlign.center),
    ),
  );
}
