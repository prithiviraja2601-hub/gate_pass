import 'bootstrap.dart';
import 'models/app_portal.dart';

/// Warden website. The same build also accepts the gate watchman role.
Future<void> main() => bootstrap(AppPortal.warden);
