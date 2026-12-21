import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../data/granin_store.dart';
import '../data/models.dart';
import 'granin_theme.dart';
import 'labels.dart';

enum EditResult { created, updated, archived, deleted }

class ProjectEditor extends StatefulWidget {
  const ProjectEditor({required this.store, this.project, super.key});

  final GraninStore store;
  final Project? project;

  @override
  State<ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<ProjectEditor> {
  late final _id = widget.project?.id ?? newId();
  late final _name = TextEditingController(text: widget.project?.name);
  late final _description = TextEditingController(
    text: widget.project?.description,
  );
  late String? _classId = widget.project?.classId;
  late final int _generation;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _generation = widget.store.generation;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _selectClass() async {
    final selection = await Navigator.of(context).push<(String?,)>(
      MaterialPageRoute(builder: (_) => _ClassPicker(selectedId: _classId)),
    );
    if (mounted && selection != null) {
      setState(() => _classId = selection.$1);
    }
  }

  Future<void> _commit(
    EditResult result,
    Future<void> Function() action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) Navigator.of(context).pop(result);
    } on StaleStoreOperation {
      if (mounted) Navigator.of(context).pop();
    } on ProjectUnavailable {
      if (mounted) showSaveError(context, 'Активная амбиция больше недоступна.');
    } catch (_) {
      if (mounted) showSaveError(context, 'Не удалось сохранить изменения.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final create = widget.project == null;
    _commit(
      create ? EditResult.created : EditResult.updated,
      () => widget.store.saveProject(
        id: _id,
        name: _name.text,
        description: _description.text,
        classId: _classId,
        create: create,
        generation: _generation,
      ),
    );
  }

  Future<void> _delete(Project project) async {
    final warning =
        'Амбиция «${project.name}» и все её записи времени будут удалены без возможности восстановления.';
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x66202D24),
      builder: (context) => Dialog(
        insetPadding: graninGutter,
        backgroundColor: GraninColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  namesRoute: true,
                  label: 'Удалить амбицию? $warning',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Удалить амбицию?', style: heading(22)),
                      const SizedBox(height: 14),
                      Text(
                        warning,
                        style: body(14, color: GraninColors.secondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: GraninButton(
                        'Отмена',
                        secondary: true,
                        onPressed: () => Navigator.pop(context, false),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GraninButton(
                        'Удалить',
                        isDestructive: true,
                        onPressed: () => Navigator.pop(context, true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && confirmed == true) {
      await _commit(
        EditResult.deleted,
        () => widget.store.deleteProject(project.id, generation: _generation),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final project = widget.project;
    final narrowEdit = project != null && MediaQuery.sizeOf(context).width < 340;
    return GraninPage(
      canPop: !_busy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScreenHeader(
            project == null ? 'Новая амбиция' : 'Редактировать амбицию',
            titleSize: narrowEdit ? 22 : 27,
          ),
          Expanded(
            child: ListView(
              padding: graninGutter.add(
                const EdgeInsets.only(top: 24, bottom: 8),
              ),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                _FieldLabel('Название', input: _nameField()),
                const SizedBox(height: 24),
                _FieldLabel(
                  'Описание',
                  optional: true,
                  input: _descriptionField(),
                  hint: 'Помогает распознать амбицию при диктовке.',
                ),
                const SizedBox(height: 24),
                _FieldLabel(
                  'Класс',
                  optional: true,
                  input: GraninCard(
                    radius: 16,
                    padding: const EdgeInsets.symmetric(
                      vertical: 10,
                      horizontal: 12,
                    ),
                    onTap: _busy ? null : _selectClass,
                    child: Row(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: GraninColors.monogram,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const SizedBox.square(
                            dimension: 38,
                            child: Icon(
                              PhosphorIconsRegular.clock,
                              size: 20,
                              color: GraninColors.forest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            classLabel(ProjectClass.byId(_classId)),
                            style: body(16, weight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          PhosphorIconsRegular.caretRight,
                          color: GraninColors.icon,
                          size: 16,
                        ),
                      ],
                    ),
                  ),
                  hint: 'Ориентир для графика амбиции.',
                ),
                if (project != null) ...[
                  const SizedBox(height: 48),
                  GraninCard(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    radius: 16,
                    child: Column(
                      children: [
                        _ProjectAction(
                          label: 'Архивировать',
                          icon: PhosphorIconsRegular.archive,
                          onTap: _busy
                              ? null
                              : () => _commit(
                                  EditResult.archived,
                                  () => widget.store.archiveProject(
                                    project.id,
                                    generation: _generation,
                                  ),
                                ),
                        ),
                        const Divider(height: 1, color: GraninColors.border),
                        _ProjectAction(
                          label: 'Удалить амбицию',
                          icon: PhosphorIconsRegular.trash,
                          color: GraninColors.danger,
                          onTap: _busy ? null : () => _delete(project),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: graninGutter.add(const EdgeInsets.symmetric(vertical: 12)),
            child: ValueListenableBuilder(
              valueListenable: _name,
              builder: (context, value, _) => GraninButton(
                'Сохранить',
                onPressed: _busy || value.text.trim().isEmpty ? null : _save,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nameField() => Semantics(
    label: 'Название',
    child: TextField(
      controller: _name,
      enabled: !_busy,
      textCapitalization: TextCapitalization.sentences,
      textInputAction: TextInputAction.next,
      style: body(17, weight: FontWeight.w600),
      decoration: _decoration('Введите название'),
    ),
  );

  Widget _descriptionField() => Semantics(
    label: 'Описание',
    child: TextField(
      controller: _description,
      enabled: !_busy,
      textCapitalization: TextCapitalization.sentences,
      keyboardType: TextInputType.multiline,
      minLines: 3,
      maxLines: 6,
      style: body(16),
      decoration: _decoration('Краткое описание'),
    ),
  );

  InputDecoration _decoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: body(16, color: GraninColors.secondary),
    filled: true,
    fillColor: GraninColors.card,
    constraints: const BoxConstraints(minHeight: 56),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: GraninColors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: GraninColors.forest),
    ),
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(
    this.label, {
    required this.input,
    this.optional = false,
    this.hint,
  });

  final String label;
  final Widget input;
  final bool optional;
  final String? hint;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [
          Text(label, style: body(14, weight: FontWeight.w700)),
          if (optional)
            Text(
              'Необязательно',
              style: body(13, color: GraninColors.secondary),
            ),
        ],
      ),
      const SizedBox(height: 8),
      input,
      if (hint != null) ...[
        const SizedBox(height: 10),
        Text(hint!, style: body(13, color: GraninColors.secondary)),
      ],
    ],
  );
}

class _ProjectAction extends StatelessWidget {
  const _ProjectAction({
    required this.label,
    required this.icon,
    required this.onTap,
    this.color = GraninColors.forest,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 51),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: body(15, weight: FontWeight.w700, color: color),
              ),
            ),
            const SizedBox(width: 8),
            Icon(PhosphorIconsRegular.caretRight, size: 16, color: color),
          ],
        ),
      ),
    ),
  );
}

class _ClassPicker extends StatelessWidget {
  const _ClassPicker({required this.selectedId});

  final String? selectedId;

  @override
  Widget build(BuildContext context) => GraninPage(
    child: Column(
      children: [
        const ScreenHeader('Класс амбиции'),
        Expanded(
          child: ListView(
            padding: graninGutter.add(const EdgeInsets.symmetric(vertical: 8)),
            children: [
              Text(
                'Выберите ожидаемое время для этой амбиции.',
                style: body(15, color: GraninColors.secondary),
              ),
              const SizedBox(height: 12),
              _option(context, 'Без класса', null),
              for (final period in ClassPeriod.values) ...[
                const SizedBox(height: 18),
                Text(
                  periodLabel(period),
                  style: body(14, weight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                for (final option in ProjectClass.catalog.where(
                  (item) => item.period == period,
                )) ...[
                  _option(context, durationLabel(option.minutes), option.id),
                  const SizedBox(height: 8),
                ],
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _option(BuildContext context, String label, String? id) {
    final selected = id == selectedId;
    void choose() => Navigator.of(context).pop((id,));
    return Semantics(
      label: classLabel(ProjectClass.byId(id)),
      checked: selected,
      inMutuallyExclusiveGroup: true,
      excludeSemantics: true,
      onTap: choose,
      child: GraninCard(
        radius: 16,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        onTap: choose,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 30),
          child: Row(
            children: [
              Expanded(
                child: Text(label, style: body(15, weight: FontWeight.w600)),
              ),
              const SizedBox(width: 12),
              Icon(
                selected
                    ? PhosphorIconsRegular.radioButton
                    : PhosphorIconsRegular.circle,
                color: GraninColors.icon,
                size: 24,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
