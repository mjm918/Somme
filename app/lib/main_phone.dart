import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'phone/phone_app.dart';
import 'src/rust/frb_generated.dart';

/// Somme on a phone. The computers start at `main.dart`:
///
///     flutter run -t lib/main_phone.dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const PhoneApp(testDir: String.fromEnvironment('SOMME_TEST_DIR')));
}
