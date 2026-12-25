import 'package:material_ui/material_ui.dart';

import '../models/app_portal.dart';
import '../models/session_user.dart';
import '../screens/login_screen.dart';
import '../screens/staff_home_screen.dart';
import '../screens/student_home_screen.dart';
import '../services/auth_service.dart';
import '../services/student_directory.dart';
import '../theme/app_theme.dart';

class GateApp extends StatefulWidget {
  const GateApp({required this.portal, super.key});

  final AppPortal portal;

  @override
  State<GateApp> createState() => _GateAppState();
}

class _GateAppState extends State<GateApp> {
  late final AuthService _auth = AuthService();
  late final StudentDirectory _directory = StudentDirectory();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: widget.portal.title,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: StreamBuilder<SessionUser?>(
        stream: _auth.sessions,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasError) {
            return const Scaffold(
              body: Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Could not read the sign-in session. Restart the emulators and refresh.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            );
          }
          final session = snapshot.data;
          if (session == null) {
            return LoginScreen(portal: widget.portal, auth: _auth);
          }
          if (!widget.portal.acceptsRole(session.role)) {
            return _WrongSite(auth: _auth, portal: widget.portal);
          }
          if (session.isStudent) {
            return StudentHomeScreen(
              session: session,
              auth: _auth,
              directory: _directory,
            );
          }
          return StaffHomeScreen(
            session: session,
            auth: _auth,
            directory: _directory,
          );
        },
      ),
    );
  }
}

class _WrongSite extends StatefulWidget {
  const _WrongSite({required this.auth, required this.portal});

  final AuthService auth;
  final AppPortal portal;

  @override
  State<_WrongSite> createState() => _WrongSiteState();
}

class _WrongSiteState extends State<_WrongSite> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.auth.signOut();
    });
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.portal == AppPortal.student
        ? 'This website is for students. Sign in with your SEC ID.'
        : 'This website is for the warden and the gate watchman.';
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 18, height: 1.4, color: AppColors.text),
          ),
        ),
      ),
    );
  }
}
