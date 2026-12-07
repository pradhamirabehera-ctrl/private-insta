import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'features/auth/otp_login_screen.dart';
import 'features/instagram/instagram_connect_screen.dart';
import 'features/instagram/instagram_deep_link.dart';
import 'features/instagram/instagram_embed_screen.dart';
import 'features/instagram/instagram_media_screen.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';

/// Key under which the user's theme choice is persisted.
const String _themeModeKey = 'theme_mode';

ThemeMode _themeModeFromString(String? value) {
  switch (value) {
    case 'light':
      return ThemeMode.light;
    case 'dark':
      return ThemeMode.dark;
    case 'system':
    default:
      return ThemeMode.system;
  }
}

Future<void> _persistThemeMode(ThemeMode mode) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_themeModeKey, mode.name);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final api = ApiClient();
  await api.init();
  // Load the persisted theme choice (defaults to System) before the first
  // frame so the app never flashes the wrong theme on launch.
  final prefs = await SharedPreferences.getInstance();
  final themeMode = ValueNotifier<ThemeMode>(
    _themeModeFromString(prefs.getString(_themeModeKey)),
  );
  // Persist every change; the whole app re-themes via the listener below.
  themeMode.addListener(() => _persistThemeMode(themeMode.value));
  runApp(PrivateInstaApp(api: api, themeMode: themeMode));
}

class PrivateInstaApp extends StatelessWidget {
  const PrivateInstaApp({super.key, required this.api, required this.themeMode});

  final ApiClient api;

  /// App-wide theme mode. Screens that offer a theme setting (see
  /// [ProfileScreen]) write to this notifier; [MaterialApp] rebuilds from it.
  final ValueNotifier<ThemeMode> themeMode;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (context, mode, _) {
        return MaterialApp(
          title: 'Private Insta',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF833AB4),
              brightness: Brightness.light,
            ),
            useMaterial3: true,
            appBarTheme: const AppBarTheme(centerTitle: false),
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF833AB4),
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
          ),
          // System by default; the user can override in Profile > Appearance.
          themeMode: mode,
          home: AuthGate(api: api, themeMode: themeMode),
          routes: {
            LoginScreen.routeName: (_) => LoginScreen(api: api),
            OtpLoginScreen.routeName: (_) => OtpLoginScreen(api: api),
            HomeScreen.routeName: (_) =>
                HomeScreen(api: api, themeMode: themeMode),
            // Instagram integration (official API, OAuth only).
            InstagramConnectScreen.routeName: (_) =>
                InstagramConnectScreen(api: api),
            InstagramMediaScreen.routeName: (_) =>
                InstagramMediaScreen(api: api),
            InstagramEmbedScreen.routeName: (_) =>
                InstagramEmbedScreen(api: api),
          },
        );
      },
    );
  }
}

/// Shows [HomeScreen] when a token is stored, otherwise [LoginScreen].
class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.api, required this.themeMode});

  final ApiClient api;
  final ValueNotifier<ThemeMode> themeMode;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final Future<bool> _loggedIn;

  @override
  void initState() {
    super.initState();
    _loggedIn = widget.api.isLoggedIn;
    // Instagram OAuth return link (privateinsta://instagram-connected).
    // Initialised once for the session; InstagramConnectScreen listens
    // for the link and refreshes its status. The screen's manual
    // "I've connected — check status" button is the fallback.
    InstagramDeepLink.init();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _loggedIn,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.data == true) {
          return HomeScreen(api: widget.api, themeMode: widget.themeMode);
        }
        return LoginScreen(api: widget.api);
      },
    );
  }
}
