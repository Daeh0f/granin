import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import 'granin_theme.dart';
import 'labels.dart';
import 'project_editor.dart';
import 'time_editor.dart';

class ProjectHistory extends StatefulWidget {
  const ProjectHistory({required this.store, required this.project, super.key});

  final GraninStore store;
  final Project project;

  @override
  State<ProjectHistory> createState() => _ProjectHistoryState();
}

class _ProjectHistoryState extends State<ProjectHistory> {
  late Project _project = widget.project;
  late Future<List<DayTotal>> _history = widget.store.history(_project.id);

  Future<void> _editProject() async {
    final result = await Navigator.of(context).push<EditResult>(
      MaterialPageRoute(
        builder: (_) => ProjectEditor(store: widget.store, project: _project),
      ),
    );
    if (!mounted || result == null) return;
    if (result == EditResult.archived || result == EditResult.deleted) {
      Navigator.of(context).pop(result);
      return;
    }
    final updated = await widget.store.project(_project.id);
    if (!mounted) return;
    if (updated == null) {
      Navigator.of(context).pop(EditResult.deleted);
      return;
    }
    setState(() {
      _project = updated;
      _history = widget.store.history(_project.id);
    });
  }

  Future<void> _addTime() async {
    final date = await Navigator.of(context).push<WorkDate>(
      MaterialPageRoute(
        builder: (_) =>
            TimeCalendar(projectName: _project.name, today: widget.store.today),
      ),
    );
    if (!mounted || date == null) return;
    try {
      final minutes = await widget.store.dayTotal(_project.id, date);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        await _editTime(DayTotal(date, minutes), add: true);
      }
    } catch (_) {
      if (mounted) {
        showSaveError(context, 'Не удалось прочитать время за дату.');
      }
    }
  }

  Future<void> _editTime(DayTotal day, {bool add = false}) async {
    final success = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TimeEditor(
          store: widget.store,
          project: _project,
          day: day,
          add: add,
        ),
      ),
    );
    if (mounted && success == true) {
      setState(() {
        _history = widget.store.history(_project.id);
      });
    }
  }

  /// The mockup's labeled pill needs room next to the name; a narrow screen or
  /// a large system font keeps the labelled action but drops it to its icon.
  Widget _editAction(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final largeText = MediaQuery.textScalerOf(context).scale(15) > 17;
    if (narrow || largeText) {
      return GraninIconButton(
        label: 'Редактировать',
        icon: PhosphorIconsRegular.pencilSimple,
        onPressed: _editProject,
      );
    }
    return GraninPill(
      label: 'Редактировать',
      icon: PhosphorIconsRegular.pencilSimple,
      onPressed: _editProject,
    );
  }

  @override
  Widget build(BuildContext context) {
    final archived = _project.isArchived;
    return GraninPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenHeader(
            _project.name,
            titleSize: 28,
            trailing: archived
                ? const GraninPill(
                    label: 'В архиве',
                    icon: PhosphorIconsRegular.archive,
                    compact: true,
                  )
                : _editAction(context),
          ),
          Expanded(
            child: FutureBuilder(
              future: _history,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: TextButton(
                      onPressed: () => setState(() {
                        _history = widget.store.history(_project.id);
                      }),
                      child: const Text(
                        'Не удалось загрузить историю. Повторить',
                      ),
                    ),
                  );
                }
                final days = snapshot.data;
                if (days == null ||
                    snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                return ListView(
                  padding: graninGutter.add(
                    const EdgeInsets.only(top: 3, bottom: 20),
                  ),
                  children: [
                    _HistoryHeader(
                      total: days.fold(0, (total, day) => total + day.minutes),
                      onAdd: archived ? null : _addTime,
                    ),
                    if (days.isEmpty)
                      GraninCard(
                        radius: 16,
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          archived
                              ? 'Записей пока нет.'
                              : 'Записей пока нет.\nДобавьте время кнопкой «+».',
                          style: body(14, color: GraninColors.secondary),
                        ),
                      )
                    else
                      GraninCard(
                        radius: 16,
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            for (var index = 0; index < days.length; index++) ...[
                              if (index > 0)
                                const Divider(
                                  height: 1,
                                  thickness: 1,
                                  indent: 16,
                                  endIndent: 16,
                                  color: GraninColors.border,
                                ),
                              _DayRow(
                                day: days[index],
                                today: widget.store.today,
                                onTap: archived
                                    ? null
                                    : () => _editTime(days[index]),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryHeader extends StatelessWidget {
  const _HistoryHeader({required this.total, required this.onAdd});

  final int total;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      GraninCard(
        color: GraninColors.forest,
        radius: 20,
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Учтено',
              style: body(
                12,
                weight: FontWeight.w600,
                color: GraninColors.onForest,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              durationLabel(total),
              style: heading(24, color: GraninColors.lime),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text('Записи времени', style: heading(18)),
            ),
          ),
          if (onAdd != null)
            GraninIconButton(
              label: 'Добавить время',
              icon: PhosphorIconsRegular.plus,
              onPressed: onAdd,
              filled: true,
            ),
        ],
      ),
      const SizedBox(height: 8),
    ],
  );
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day, required this.today, this.onTap});

  final DayTotal day;
  final WorkDate today;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 21),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  historyDateLabel(day.date, today),
                  style: body(15, weight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  durationLabel(day.minutes),
                  style: body(15, weight: FontWeight.w700),
                  textAlign: TextAlign.end,
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 8),
                const Icon(
                  PhosphorIconsRegular.caretRight,
                  size: 16,
                  color: GraninColors.icon,
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
