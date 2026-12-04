import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shell/home_shell.dart';
import 'shell/phone_desk.dart';

String resolveApiBase(SharedPreferences preferences) {
  if (kIsWeb) {
    final origin = Uri.base.origin;
    if (origin.isNotEmpty && origin != 'null') return origin;
  }
  final saved = preferences.getString('api_base');
  if (saved != null && saved.isNotEmpty) return saved;
  const fromEnvironment = String.fromEnvironment('API_BASE', defaultValue: '');
  if (fromEnvironment.isNotEmpty) return fromEnvironment;
  return 'http://127.0.0.1:8741';
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  runApp(LiquidityApp(initialBaseUrl: resolveApiBase(preferences)));
}

class LiquidityApp extends StatefulWidget {
  const LiquidityApp({super.key, required this.initialBaseUrl});

  final String initialBaseUrl;

  @override
  State<LiquidityApp> createState() => _LiquidityAppState();
}

class _LiquidityAppState extends State<LiquidityApp> {
  late String _baseUrl = widget.initialBaseUrl;

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xFFD4A853);
    const surface = Color(0xFF12171D);
    final scheme = ColorScheme.fromSeed(seedColor: gold, brightness: Brightness.dark).copyWith(
      surface: surface,
      primary: gold,
    );
    return MaterialApp(
      title: 'LiquidityPro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFF0B0E11),
        appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF0E1318), foregroundColor: Color(0xFFE6EDF3)),
        navigationRailTheme: const NavigationRailThemeData(backgroundColor: Color(0xFF0E1318)),
        dividerColor: const Color(0xFF24303A),
      ),
      home: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
          ? const PhoneDesk()
          : HomeShell(
              baseUrl: _baseUrl,
              onBaseUrl: (value) => setState(() => _baseUrl = value),
            ),
    );
  }
}
