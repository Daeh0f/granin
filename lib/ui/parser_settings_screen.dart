import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../dictation/parser_settings.dart';
import 'granin_theme.dart';

class ParserSettingsScreen extends StatefulWidget {
  const ParserSettingsScreen({super.key});

  @override
  State<ParserSettingsScreen> createState() => _ParserSettingsScreenState();
}

class _ParserSettingsScreenState extends State<ParserSettingsScreen> {
  static const _platform = PlatformParserSettings();
  late Future<ParserSettings> _load = _platform.read();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _load,
    builder: (context, snapshot) {
      final settings = snapshot.data;
      if (settings != null) return _ParserForm(settings: settings);
      return GraninPage(
        child: Column(
          children: [
            const _ParserHeader(),
            Expanded(
              child: Center(
                child: snapshot.hasError
                    ? TextButton(
                        onPressed: () =>
                            setState(() => _load = _platform.read()),
                        child: const Text(
                          'Не удалось прочитать настройки. Повторить',
                        ),
                      )
                    : const CircularProgressIndicator(),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _ParserHeader extends StatelessWidget {
  const _ParserHeader();

  @override
  Widget build(BuildContext context) =>
      const ScreenHeader('Текстовый разбор', titleMaxLines: null);
}

class _ParserForm extends StatefulWidget {
  const _ParserForm({required this.settings});

  final ParserSettings settings;

  @override
  State<_ParserForm> createState() => _ParserFormState();
}

class _ParserFormState extends State<_ParserForm> {
  static const _platform = PlatformParserSettings();
  late final _url = TextEditingController(
    text: widget.settings.baseUrl.toString(),
  );
  late final _model = TextEditingController(text: widget.settings.model);
  final _key = TextEditingController();
  late Uri? _lastUrl = widget.settings.baseUrl;
  bool _saving = false;

  Uri? get _baseUrl {
    try {
      return parserBaseUrl(_url.text);
    } on FormatException {
      return null;
    }
  }

  bool get _addressChanged => _baseUrl != widget.settings.baseUrl;

  @override
  void dispose() {
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  void _editAddress() {
    final url = _baseUrl;
    if (url != _lastUrl) _key.clear();
    setState(() => _lastUrl = url);
  }

  String get _keyHint {
    if (_key.text.trim().isNotEmpty) return 'Ключ скрыт при вводе.';
    if (widget.settings.hasKey) {
      return _addressChanged
          ? 'Сохранённый ключ привязан к прежнему адресу. '
                'Если нужна авторизация, введите новый ключ.'
          : 'Ключ сохранён для этого адреса.';
    }
    final url = _baseUrl;
    if (url != null &&
        ParserSettings(baseUrl: url, model: _model.text).requiresKey) {
      return 'Для DeepSeek требуется ключ API.';
    }
    return _addressChanged ||
            widget.settings.baseUrl == ParserSettings.defaults.baseUrl
        ? 'Заполните, если сервер требует авторизацию.'
        : 'Этот адрес настроен без ключа.';
  }

  Future<void> _save(Uri url, String model, String? key) async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await _platform.save(url.toString(), model, key: key);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        showSaveError(
          context,
          error.code == 'invalid_parser_settings'
              ? 'Проверьте адрес сервера и ключ API.'
              : 'Не удалось сохранить настройки.',
        );
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showSaveError(context, 'Не удалось сохранить настройки.');
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final url = _baseUrl;
    final model = _model.text.trim();
    final key = _key.text.trim();
    final canSave =
        !_saving &&
        url != null &&
        model.isNotEmpty &&
        (key.isEmpty || url.scheme == 'https') &&
        (_addressChanged || model != widget.settings.model || key.isNotEmpty);
    final urlHint = url == null && _url.text.trim().isNotEmpty
        ? 'Введите корректный HTTP или HTTPS адрес без параметров.'
        : 'Адрес OpenAI-совместимого сервиса с префиксом, '
              'если он нужен, например /v1.';
    final stackActions =
        MediaQuery.sizeOf(context).width - graninGutter.horizontal <
        MediaQuery.textScalerOf(context).scale(16) * 16;
    final cancel = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: GraninButton(
        'Отмена',
        secondary: true,
        onPressed: _saving ? null : () => Navigator.of(context).pop(),
      ),
    );
    final save = GraninButton(
      'Сохранить',
      onPressed: canSave
          ? () => _save(url, model, key.isEmpty ? null : key)
          : null,
    );
    return GraninPage(
      canPop: !_saving,
      child: Column(
        children: [
          const _ParserHeader(),
          Expanded(
            child: ListView(
              padding: graninGutter.add(
                const EdgeInsets.only(top: 20, bottom: 20),
              ),
              children: [
                _ParserField(
                  label: 'Базовый URL',
                  placeholder: 'https://адрес-сервера/v1',
                  controller: _url,
                  keyboard: TextInputType.url,
                  onChanged: _editAddress,
                  enabled: !_saving,
                ),
                _Hint(urlHint),
                const SizedBox(height: 13),
                _ParserField(
                  label: 'Имя модели',
                  placeholder: 'Имя модели на сервере',
                  controller: _model,
                  onChanged: () => setState(() {}),
                  enabled: !_saving,
                ),
                const SizedBox(height: 16),
                _ParserField(
                  label: 'Ключ API',
                  note:
                      url != null &&
                          ParserSettings(baseUrl: url, model: model).requiresKey
                      ? null
                      : 'Если нужен',
                  placeholder: widget.settings.hasKey && !_addressChanged
                      ? '••••••••••••'
                      : 'Введите ключ API',
                  controller: _key,
                  obscure: true,
                  onChanged: () => setState(() {}),
                  enabled: !_saving,
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 45),
                  child: _Hint(
                    key.isNotEmpty && url?.scheme == 'http'
                        ? 'Для передачи ключа API необходим HTTPS.'
                        : _keyHint,
                  ),
                ),
                const SizedBox(height: 34),
                const _ServerDisclosure(),
                if (stackActions) ...[
                  const SizedBox(height: 20),
                  cancel,
                  const SizedBox(height: 8),
                  save,
                ],
              ],
            ),
          ),
          if (!stackActions)
            Padding(
              padding: graninGutter.add(const EdgeInsets.only(bottom: 20)),
              child: Row(
                children: [
                  Expanded(flex: 2, child: cancel),
                  const SizedBox(width: 12),
                  Expanded(flex: 3, child: save),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ParserField extends StatelessWidget {
  const _ParserField({
    required this.label,
    required this.placeholder,
    required this.controller,
    required this.onChanged,
    required this.enabled,
    this.note,
    this.keyboard,
    this.obscure = false,
  });

  final String label;
  final String placeholder;
  final TextEditingController controller;
  final VoidCallback onChanged;
  final bool enabled;
  final String? note;
  final TextInputType? keyboard;
  final bool obscure;

  @override
  Widget build(BuildContext context) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: GraninColors.border),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: body(
                    14,
                    weight: FontWeight.w700,
                  ).copyWith(height: 22 / 14),
                ),
              ),
              if (note case final text?)
                Expanded(
                  child: Text(
                    text,
                    textAlign: TextAlign.end,
                    style: body(13, color: GraninColors.secondary),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            keyboardType: keyboard,
            textInputAction: obscure
                ? TextInputAction.done
                : TextInputAction.next,
            obscureText: obscure,
            enableSuggestions: false,
            autocorrect: false,
            enableIMEPersonalizedLearning: !obscure,
            enabled: enabled,
            onChanged: (_) => onChanged(),
            style: body(16, weight: FontWeight.w600).copyWith(height: 26 / 16),
            decoration: InputDecoration(
              hintText: placeholder,
              hintStyle: body(
                16,
                color: GraninColors.secondary,
              ).copyWith(height: 26 / 16),
              filled: true,
              fillColor: GraninColors.card,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 15,
              ),
              border: border,
              enabledBorder: border,
              disabledBorder: border,
              focusedBorder: border.copyWith(
                borderSide: const BorderSide(color: GraninColors.forest),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: Text(
      text,
      style: body(13, color: GraninColors.secondary).copyWith(height: 20 / 13),
    ),
  );
}

class _ServerDisclosure extends StatelessWidget {
  const _ServerDisclosure();

  @override
  Widget build(BuildContext context) => GraninCard(
    color: GraninColors.filter,
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Что получает сервер',
          style: body(14, weight: FontWeight.w700).copyWith(height: 22 / 14),
        ),
        const SizedBox(height: 5),
        Text(
          'Сервер получает расшифровку, названия и описания активных амбиций. '
          'Звук остаётся на устройстве.',
          style: body(14).copyWith(height: 22 / 14),
        ),
      ],
    ),
  );
}
