import 'bootstrap.dart';
import 'models/app_portal.dart';

/// Student website. Leave cannot be requested from here.
Future<void> main() => bootstrap(AppPortal.student);
