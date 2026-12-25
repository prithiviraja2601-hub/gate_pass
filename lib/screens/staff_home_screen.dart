import 'package:material_ui/material_ui.dart';

import '../models/session_user.dart';
import '../services/auth_service.dart';
import '../services/gate_service.dart';
import '../services/student_directory.dart';
import '../services/warden_service.dart';
import 'warden_dashboard_screen.dart';
import 'watchman_gate_screen.dart';

class StaffHomeScreen extends StatefulWidget {
  const StaffHomeScreen({
    required this.session,
    required this.auth,
    required this.directory,
    super.key,
  });

  final SessionUser session;
  final AuthService auth;
  final StudentDirectory directory;

  @override
  State<StaffHomeScreen> createState() => _StaffHomeScreenState();
}

class _StaffHomeScreenState extends State<StaffHomeScreen> {
  late final WardenService _wardenService = WardenService();
  late final GateService _gateService = GateService();

  @override
  Widget build(BuildContext context) {
    final watchman = widget.session.isWatchman;
    return Scaffold(
      appBar: AppBar(
        title: Text(watchman ? 'Gate' : 'Warden'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: widget.auth.signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: SafeArea(
        child: watchman
            ? WatchmanGateScreen(
                session: widget.session,
                gateService: _gateService,
              )
            : WardenDashboardScreen(
                session: widget.session,
                directory: widget.directory,
                wardenService: _wardenService,
              ),
      ),
    );
  }
}
