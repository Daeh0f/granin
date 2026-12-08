import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import 'granin_theme.dart';
import 'labels.dart';
import 'project_editor.dart';
import 'project_history.dart';

enum _Section { active, archived, inbox }

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({required this.store, super.key});

  final GraninStore store;

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  late Future<(List<Project>, List<InboxReport>)> _content = _load();
  _Section _section = _Section.active;

  Future<(List<Project>, List<InboxReport>)> _load() async =>
      (await widget.store.projects(), await widget.store.inbox());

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

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _content,
    builder: (context, snapshot) {
      final (projects, reports) =
          snapshot.data ?? (<Project>[], <InboxReport>[]);
      final ready =
          snapshot.connectionState == ConnectionState.done && snapshot.hasData;
      final inbox = _section == _Section.inbox;
      final archive = _section == _Section.archived;
      final visible = projects
          .where((project) => project.isArchived == archive)
          .toList();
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
                const EdgeInsets.only(top: 8, bottom: 12),
              ),
              child: Semantics(
                header: true,
                child: Text(inbox ? 'Разбор' : 'Проекты', style: heading(37)),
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
                  ? _InboxList(reports)
                  : visible.isEmpty
                  ? _EmptyProjects(
                      archive: archive,
                      anyProjects: projects.isNotEmpty,
                    )
                  : ListView(
                      key: PageStorageKey(_section),
                      padding: graninGutter.add(
                        const EdgeInsets.symmetric(vertical: 20),
                      ),
                      children: [
                        if (!archive) ...[
                          Text('Время по проектам', style: heading(18)),
                          const SizedBox(height: 12),
                        ],
                        for (final project in visible) ...[
                          _ProjectRow(
                            project: project,
                            today: widget.store.today,
                            onTap: () => _open(project),
                          ),
                          const SizedBox(height: 8),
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
                  'Новый проект',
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
              _tab('Проекты', PhosphorIconsRegular.folderSimple, false),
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      padding: graninGutter,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Align(
          alignment: const Alignment(0, -0.22),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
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
                      ? 'Нет активных проектов'
                      : 'Пока нет проектов',
                  style: heading(23),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                Text(
                  archive
                      ? 'Здесь появятся проекты, которые вы архивируете.'
                      : anyProjects
                      ? 'Создайте проект, чтобы\nучитывать время работы над ним.'
                      : 'Создайте первый проект, чтобы\nучитывать время работы над ним.',
                  style: body(archive ? 16 : 14, color: GraninColors.secondary),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow({
    required this.project,
    required this.today,
    required this.onTap,
  });

  final Project project;
  final WorkDate today;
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
    return GraninCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      radius: 16,
      onTap: onTap,
      child: Row(
        children: [
          ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: GraninColors.monogram,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SizedBox.square(
                dimension: 44,
                child: Center(
                  child: Text(
                    project.name.characters.first.toUpperCase(),
                    maxLines: 1,
                    style: heading(19, color: GraninColors.forest),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  project.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: body(17, weight: FontWeight.w700),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    style: body(12, color: GraninColors.secondary),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(
            PhosphorIconsRegular.caretRight,
            size: 16,
            color: GraninColors.icon,
          ),
        ],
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
