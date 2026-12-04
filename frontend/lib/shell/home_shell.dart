import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../features/home_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.baseUrl, required this.onBaseUrl});

  final String baseUrl;
  final ValueChanged<String> onBaseUrl;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  @override
  Widget build(BuildContext context) {
    final api = LiquidityApi(widget.baseUrl);
    return Scaffold(
      appBar: AppBar(
        title: const Text('LiquidityPro'),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(child: Text('Follow the plan. You place the trade.')),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: HomePage(api: api),
      ),
    );
  }
}
