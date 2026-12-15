import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'data/granin_store.dart';
import 'dev/fixture.dart';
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

class GraninApp extends StatelessWidget {
  const GraninApp({required this.database, super.key});

  final Future<GraninStore> database;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Granin',
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    debugShowCheckedModeBanner: false,
    theme: graninTheme(),
    home: FutureBuilder(
      future: database,
      builder: (context, snapshot) {
        final store = snapshot.data;
        if (store != null) return ProjectsScreen(store: store);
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
