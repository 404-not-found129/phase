import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'core/app_state.dart';
import 'core/phone_updates.dart';
import 'core/radio.dart';
import 'core/services.dart';
import 'core/store.dart';
import 'screens/shell.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _registerLicences();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final dir = await getApplicationDocumentsDirectory();
  final cache = await getTemporaryDirectory();
  final state = AppState(
    store: FileStore(dir),
    services: PhoneServices(),
    radio: BleRadio(),
    updatePort: Platform.isAndroid ? PhoneUpdates(Directory('${cache.path}/updates')) : null,
  );
  await state.load();
  runApp(PhaseApp(state: state));
  if (state.settings.autoUpdate) unawaited(state.updates.auto());
}

class PhaseApp extends StatelessWidget {
  const PhaseApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => AppScope(
        state: state,
        child: MaterialApp(
          title: 'Phase',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          home: const Shell(),
        ),
      );
}

/// Adds the licences of bundled fonts and of the projects whose published
/// protocol notes this app builds on to the in-app licence page.
void _registerLicences() {
  const entries = {
    'Barlow': 'assets/fonts/OFL-Barlow.txt',
    'IBM Plex Mono': 'assets/fonts/OFL-IBMPlexMono.txt',
    'fardriver-controllers': 'assets/licences/MIT-fardriver-controllers.txt',
    'trailtune': 'assets/licences/MIT-trailtune.txt',
  };
  LicenseRegistry.addLicense(() async* {
    for (final e in entries.entries) {
      yield LicenseEntryWithLineBreaks([e.key], await rootBundle.loadString(e.value));
    }
  });
}
