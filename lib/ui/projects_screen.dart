import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import '../data/statistics.dart';
import '../dictation/dictation_scope.dart';
import '../dictation/voice_capture.dart';
import 'granin_theme.dart';
import 'labels.dart';
import 'project_editor.dart';
import 'project_history.dart';
import 'settings_screen.dart';
import 'statistics_screen.dart';
import 'weekly_summary_card.dart';

enum _Section { active, archived, inbox }

typedef _ProjectsContent = (WeeklySummary, List<InboxReport>);

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({required this.store, super.key});

  final GraninStore store;

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  late Future<_ProjectsContent> _content;
  late WorkDate _loadedDay;
  late final AppLifecycleListener _lifecycle;
  Timer? _midnight;
  late StreamSubscription<void> _inboxChanges;
  Future<void>? _protectInbox;
  _Section _section = _Section.active;

  @override
  void initState() {
    super.initState();
    _content = _load();
    _inboxChanges = widget.store.inboxChanges.listen((_) => _refresh(null));
    _lifecycle = AppLifecycleListener(onResume: _checkDay);
    _scheduleMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    unawaited(_inboxChanges.cancel());
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ProjectsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      unawaited(_inboxChanges.cancel());
      _inboxChanges = widget.store.inboxChanges.listen((_) => _refresh(null));
      _content = _load();
    }
  }

  Future<_ProjectsContent> _load() async {
    _loadedDay = widget.store.today;
    return (await widget.store.weeklySummary(), await widget.store.inbox());
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = DateTime.now();
    final nextDay = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(nextDay.difference(now), _checkDay);
  }

  void _checkDay() {
    if (widget.store.today != _loadedDay) _refresh(null);
    _scheduleMidnight();
  }

  void _refresh(EditResult? result) {
    setState(() {
      _section = switch (result) {
        EditResult.archived => _Section.archived,
        EditResult.deleted || EditResult.created => _Section.active,
        _ => _section,
      };
      _content = _load();
    });
  }

  Future<void> _create() async {
    final result = await Navigator.of(context).push<EditResult>(
      MaterialPageRoute(builder: (_) => ProjectEditor(store: widget.store)),
    );
    if (mounted && result != null) _refresh(result);
  }

  Future<void> _open(Project project) async {
    final result = await Navigator.of(context).push<EditResult>(
      MaterialPageRoute(
        builder: (_) => ProjectHistory(store: widget.store, project: project),
      ),
    );
    if (mounted) _refresh(result);
  }

  Future<void> _openStatistics() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => StatisticsScreen(store: widget.store)),
    );
    if (mounted) _refresh(null);
  }

  void _openSettings() {
    final dictation = context
        .getInheritedWidgetOfExactType<DictationScope>()
        ?.dictation;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          store: widget.store,
          onRestored: _reloadAfterRestore,
          dictation: dictation,
        ),
      ),
    );
  }

  Widget _inboxList(List<InboxReport> reports) {
    if (reports.isEmpty) return _InboxList(reports);
    return FutureBuilder<void>(
      future: _protectInbox ??= const AndroidVoiceCapture().protectScreen(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() => _protectInbox = null),
              child: const Text('Не удалось защитить экран. Повторить'),
            ),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return _InboxList(reports);
      },
    );
  }

  Future<void> _reloadAfterRestore() async {
    final reloaded = _load();
    setState(() {
      _section = _Section.active;
      _content = reloaded;
    });
    try {
      await reloaded;
    } catch (_) {
      // The list shows its retry action if reading the new data fails.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    key: ValueKey(widget.store.generation),
    future: _content,
    builder: (context, snapshot) {
      final (summary, reports) = snapshot.data ?? (null, <InboxReport>[]);
      final projects = summary?.projects ?? const <Project>[];
      final ready = snapshot.hasData;
      final inbox = _section == _Section.inbox;
      final archive = _section == _Section.archived;
      final visible = projects
          .where((project) => project.isArchived == archive)
          .toList();
      final projectCount = visible.length;
      final projectHeading = (summary?.roundedLoadPercent ?? 0) <= 100
          ? 'Время по амбициям'
          : 'Время по $projectCount '
                '${projectCount % 10 == 1 && projectCount % 100 != 11 ? 'амбиции' : 'амбициям'}';
      return GraninPage(
        bottom: _BottomNav(
          inboxSelected: inbox,
          reportCount: reports.length,
          choose: (value) => setState(() {
            _section = value ? _Section.inbox : _Section.active;
          }),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: graninGutter.add(
                inbox
                    ? const EdgeInsets.only(top: 8, bottom: 12)
                    : const EdgeInsets.only(top: 12, bottom: 16),
              ),
              child: inbox
                  ? Semantics(
                      header: true,
                      child: Text('Разбор', style: heading(37)),
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: AlignmentDirectional.centerStart,
                              child: Text('Амбиции', style: heading(37)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        GraninIconButton(
                          label: 'Настройки',
                          icon: PhosphorIconsRegular.slidersHorizontal,
                          onPressed: _openSettings,
                        ),
                      ],
                    ),
            ),
            if (!inbox)
              Padding(
                padding: graninGutter,
                child: _StatusFilter(
                  archived: archive,
                  choose: (archived) => setState(() {
                    _section = archived ? _Section.archived : _Section.active;
                  }),
                ),
              ),
            Expanded(
              child: snapshot.hasError
                  ? Center(
                      child: TextButton(
                        onPressed: () => _refresh(null),
                        child: const Text(
                          'Не удалось загрузить данные. Повторить',
                        ),
                      ),
                    )
                  : !ready
                  ? const Center(child: CircularProgressIndicator())
                  : inbox
                  ? _inboxList(reports)
                  : CustomScrollView(
                      key: PageStorageKey((_section, widget.store.generation)),
                      slivers: [
                        if (!archive && summary != null && summary.hasProjects)
                          SliverPadding(
                            padding: graninGutter.add(
                              const EdgeInsets.only(top: 20),
                            ),
                            sliver: SliverToBoxAdapter(
                              child: WeeklySummaryCard(
                                summary: summary,
                                onTap: _openStatistics,
                              ),
                            ),
                          ),
                        if (visible.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: _EmptyProjects(
                              archive: archive,
                              anyProjects: projects.isNotEmpty,
                            ),
                          )
                        else ...[
                          if (!archive)
                            SliverPadding(
                              padding: graninGutter.add(
                                const EdgeInsets.only(top: 14, bottom: 12),
                              ),
                              sliver: SliverToBoxAdapter(
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    projectHeading,
                                    style: heading(18)
                                        .copyWith(height: 29 / 18),
                                  ),
                                ),
                              ),
                            ),
                          SliverPadding(
                            padding: graninGutter.add(
                              EdgeInsets.only(
                                top: archive ? 20 : 0,
                                bottom: 20,
                              ),
                            ),
                            sliver: SliverList.separated(
                              itemCount: visible.length,
                              findItemIndexCallback: (key) {
                                final id = (key as ValueKey<String>).value;
                                final index = visible.indexWhere(
                                  (project) => project.id == id,
                                );
                                return index < 0 ? null : index;
                              },
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (context, index) {
                                final project = visible[index];
                                return _ProjectRow(
                                  key: ValueKey(project.id),
                                  project: project,
                                  today: widget.store.today,
                                  minutes: archive
                                      ? null
                                      : summary?.actualMinutesByProject[project
                                                .id] ??
                                            0,
                                  goalMet:
                                      summary?.isGoalMet(project.id) ?? false,
                                  onTap: () => _open(project),
                                );
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
            if (_section == _Section.active)
              Padding(
                padding: graninGutter.add(
                  const EdgeInsets.only(top: 8, bottom: 16),
                ),
                child: GraninButton(
                  'Новая амбиция',
                  icon: PhosphorIconsRegular.plus,
                  onPressed: ready ? _create : null,
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _StatusFilter extends StatelessWidget {
  const _StatusFilter({required this.archived, required this.choose});

  final bool archived;
  final ValueChanged<bool> choose;

  @override
  Widget build(BuildContext context) => Material(
    color: GraninColors.filter,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Row(
      children: [
        _tab('Активные', false),
        _tab('Архив', true, icon: PhosphorIconsRegular.archive),
      ],
    ),
  );

  Widget _tab(String label, bool isArchive, {IconData? icon}) {
    final selected = archived == isArchive;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: () => choose(isArchive),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Ink(
              decoration: BoxDecoration(
                color: selected ? GraninColors.card : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 18),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          style: body(
                            14,
                            weight: FontWeight.w700,
                            color: selected
                                ? GraninColors.text
                                : GraninColors.secondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({
    required this.inboxSelected,
    required this.reportCount,
    required this.choose,
  });

  final bool inboxSelected;
  final int reportCount;
  final ValueChanged<bool> choose;

  @override
  Widget build(BuildContext context) => Material(
    color: GraninColors.card,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: GraninColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Row(
            children: [
              _tab('Амбиции', PhosphorIconsRegular.folderSimple, false),
              _tab('Разбор', PhosphorIconsRegular.tray, true),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _tab(String title, IconData icon, bool inbox) {
    final selected = inbox == inboxSelected;
    final badge = inbox && reportCount > 0;
    return Expanded(
      child: Semantics(
        selected: selected,
        label: badge ? '$title, ожидает: $reportCount' : title,
        button: true,
        onTap: () => choose(inbox),
        excludeSemantics: true,
        child: InkWell(
          onTap: () => choose(inbox),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: selected
                            ? GraninColors.lime
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: SizedBox(
                        width: 62,
                        height: 28,
                        child: Icon(icon, size: 21, color: GraninColors.forest),
                      ),
                    ),
                    if (badge)
                      Positioned(
                        right: 0,
                        top: -1,
                        child: DecoratedBox(
                          decoration: const ShapeDecoration(
                            shape: StadiumBorder(),
                            color: GraninColors.forest,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              '$reportCount',
                              style: body(11, color: GraninColors.lime),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  style: body(
                    12,
                    weight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyProjects extends StatelessWidget {
  const _EmptyProjects({required this.archive, required this.anyProjects});

  final bool archive;
  final bool anyProjects;

  @override
  Widget build(BuildContext context) => Align(
    alignment: const Alignment(0, -0.22),
    child: Padding(
      padding: graninGutter.add(const EdgeInsets.symmetric(vertical: 20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!archive) ...[
            Image.asset(
              'assets/images/empty-projects.png',
              width: 140,
              height: 140,
            ),
            const SizedBox(height: 16),
          ],
          Text(
            archive
                ? 'Архив пока пуст'
                : anyProjects
                ? 'Нет активных амбиций'
                : 'Пока нет амбиций',
            style: heading(23),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          Text(
            archive
                ? 'Здесь появятся амбиции, которые вы архивируете.'
                : anyProjects
                ? 'Создайте амбицию, чтобы\nучитывать время работы над ней.'
                : 'Создайте первую амбицию, чтобы\nучитывать время работы над ней.',
            style: body(archive ? 16 : 14, color: GraninColors.secondary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    ),
  );
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.today,
    required this.minutes,
    required this.goalMet,
    required this.onTap,
    required super.key,
  });

  final Project project;
  final WorkDate today;
  final int? minutes;
  final bool goalMet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final archivedOn = project.archivedOn;
    final projectClass = project.projectClass;
    final subtitle = archivedOn != null
        ? 'В архиве с ${dateLabel(archivedOn, today)}'
        : projectClass == null
        ? null
        : classLabel(projectClass);
    final actual = minutes == null ? null : durationLabel(minutes!);
    final textColor = goalMet
        ? GraninColors.completedProjectText
        : GraninColors.text;
    return Semantics(
      button: true,
      label: [
        project.name,
        ?subtitle,
        if (actual != null) 'За неделю $actual',
        if (goalMet) 'Цель выполнена',
      ].join('. '),
      hint: 'Открыть амбицию',
      excludeSemantics: true,
      onTap: onTap,
      child: GraninCard(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
        radius: 16,
        color: goalMet ? GraninColors.completedProjectCard : GraninColors.card,
        borderColor: GraninColors.border,
        onTap: onTap,
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: goalMet
                    ? GraninColors.completedProjectMonogram
                    : GraninColors.monogram,
                borderRadius: BorderRadius.circular(13),
              ),
              child: SizedBox.square(
                dimension: 44,
                child: Center(
                  child: Text(
                    project.name.characters.first.toUpperCase(),
                    maxLines: 1,
                    style: heading(
                      18,
                      color: goalMet ? textColor : GraninColors.forest,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: body(17, weight: FontWeight.w700, color: textColor),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: body(
                        12,
                        color: goalMet
                            ? GraninColors.completedProjectSubtitle
                            : GraninColors.secondary,
                      ),
                    ),
                ],
              ),
            ),
            if (actual != null) ...[
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: Text(
                  actual,
                  textAlign: TextAlign.end,
                  style: body(14, weight: FontWeight.w700, color: textColor),
                ),
              ),
            ],
            const SizedBox(width: 4),
            Icon(
              PhosphorIconsRegular.caretRight,
              size: 15,
              color: goalMet
                  ? GraninColors.completedProjectIcon
                  : GraninColors.icon,
            ),
          ],
        ),
      ),
    );
  }
}

class _InboxList extends StatelessWidget {
  const _InboxList(this.reports);

  final List<InboxReport> reports;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) {
      return Center(
        child: Text(
          'Нет записей для разбора',
          style: heading(22),
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView.separated(
      padding: graninGutter,
      itemCount: reports.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final report = reports[index];
        return GraninCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(report.transcript),
              if (report.minutes case final minutes?)
                Text(
                  durationLabel(minutes),
                  style: body(14, weight: FontWeight.w700),
                ),
            ],
          ),
        );
      },
    );
  }
}
