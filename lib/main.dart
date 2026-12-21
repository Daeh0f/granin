import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'data/granin_store.dart';
import 'dev/fixture.dart';
import 'dictation/dictation.dart';
import 'dictation/dictation_hotkey.dart';
import 'dictation/dictation_scope.dart';
import 'ui/granin_theme.dart';
import 'ui/projects_screen.dart';

/// Set with `--dart-define=GRANIN_FIXTURE=demo` for visual verification.
const _fixture = String.fromEnvironment('GRANIN_FIXTURE');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Montserrat',
    ], await rootBundle.loadString('assets/fonts/Montserrat-OFL.txt'));
    yield LicenseEntryWithLineBreaks([
      'Noto Sans',
    ], await rootBundle.loadString('assets/fonts/NotoSans-OFL.txt'));
  });
  runApp(
    GraninApp(
      database: kDebugMode && _fixture.isNotEmpty
          ? VisualFixture.open(_fixture)
          : GraninStore.open(),
    ),
  );
}

class GraninApp extends StatefulWidget {
  const GraninApp({required this.database, super.key});

  final Future<GraninStore> database;

  @override
  State<GraninApp> createState() => _GraninAppState();
}

class _GraninAppState extends State<GraninApp> {
  late Future<Dictation> _dictation;
  DictationHotkey? _hotkey;

  @override
  void initState() {
    super.initState();
    _connectDictation();
  }

  void _connectDictation() {
    final database = widget.database;
    _dictation = database.then((store) {
      final dictation = Dictation.android(store);
      if (mounted && widget.database == database) {
        _hotkey = DictationHotkey(dictation)..attach();
      }
      return dictation;
    });
  }

  @override
  void didUpdateWidget(GraninApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.database != oldWidget.database) {
      _hotkey?.dispose();
      _hotkey = null;
      _connectDictation();
    }
  }

  @override
  void dispose() {
    _hotkey?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Granin',
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    debugShowCheckedModeBanner: false,
    theme: graninTheme(),
    home: FutureBuilder(
      future: _dictation,
      builder: (context, snapshot) {
        final dictation = snapshot.data;
        if (dictation != null) {
          return DictationScope(
            dictation: dictation,
            child: ProjectsScreen(store: dictation.store),
          );
        }
        return GraninPage(
          child: Center(
            child: snapshot.hasError
                ? const Text('Не удалось открыть хранилище.')
                : const CircularProgressIndicator(),
          ),
        );
      },
    ),
  );
}
