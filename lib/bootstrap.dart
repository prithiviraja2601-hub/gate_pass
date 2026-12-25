import 'package:material_ui/material_ui.dart';

import 'app/gate_app.dart';
import 'models/app_portal.dart';
import 'services/firebase_setup.dart';

Future<void> bootstrap(AppPortal portal) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initFirebase();
  runApp(GateApp(portal: portal));
}
