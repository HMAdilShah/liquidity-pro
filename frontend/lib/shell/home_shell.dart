import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  String _style = 'liquidity';
  final Map<String, bool> _enabled = {
    'liquidity': true,
    'price': true,
    'swing': true,
  };

  static const _desks = [
    ('liquidity', 'Liquidity', 'Sweep and reclaim'),
    ('price', 'Price action', 'Engulfing after a push'),
    ('swing', 'Swing trades', 'Pullback to the trend swing'),
  ];

  @override
  void initState() {
    super.initState();
    _loadEnabled();
  }

  Future<void> _loadEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('desk-enabled');
    if (!mounted || raw == null || raw.isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return;
    setState(() {
      for (final desk in _desks) {
        final value = decoded[desk.$1];
        if (value is bool) _enabled[desk.$1] = value;
      }
    });
  }

  Future<void> _setEnabled(String id, bool value) async {
    setState(() => _enabled[id] = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('desk-enabled', jsonEncode(_enabled));
  }

  Set<String> get _enabledStyles => {for (final entry in _enabled.entries) if (entry.value) entry.key};

  @override
  Widget build(BuildContext context) {
    final api = LiquidityApi(widget.baseUrl);
    return Scaffold(
      appBar: AppBar(
        title: Text(_desks.firstWhere((desk) => desk.$1 == _style).$2),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(child: Text('Follow the plan. You place the trade.')),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final page = Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: HomePage(
              api: api,
              style: _style,
              enabled: _enabledStyles,
              onStyle: (value) => setState(() => _style = value),
            ),
          );
          if (constraints.maxWidth < 860) {
            return Column(
              children: [
                _deskPicker(false),
                Expanded(child: page),
              ],
            );
          }
          return Row(
            children: [
              _deskPicker(true),
              Expanded(child: page),
            ],
          );
        },
      ),
    );
  }

  Widget _deskPicker(bool rail) {
    final tiles = [
      for (final desk in _desks)
        _deskButton(desk.$1, desk.$2, desk.$3, rail),
    ];
    if (!rail) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Column(
        children: [
          Row(children: tiles.map((tile) => Expanded(child: tile)).toList()),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final desk in _desks)
                Expanded(child: _deskSwitch(desk.$1, desk.$2, compact: true)),
            ],
          ),
        ],
      ),
      );
    }
    return Container(
      width: 220,
      color: const Color(0xFF0E1318),
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Desks', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          ...tiles,
          const SizedBox(height: 16),
          const Text('Settings', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('Turn a desk off and its trades stop.', style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12)),
          const SizedBox(height: 8),
          for (final desk in _desks) _deskSwitch(desk.$1, desk.$2),
        ],
      ),
    );
  }

  Widget _deskSwitch(String id, String title, {bool compact = false}) {
    final label = compact
        ? switch (id) {
            'price' => 'Price',
            'swing' => 'Swing',
            _ => 'Liquidity',
          }
        : title;
    return Row(
      children: [
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
        Switch(
          value: _enabled[id] ?? true,
          onChanged: (value) => _setEnabled(id, value),
        ),
      ],
    );
  }

  Widget _deskButton(String id, String title, String detail, bool rail) {
    final selected = _style == id;
    return Padding(
      padding: EdgeInsets.only(right: rail ? 0 : 8, bottom: rail ? 8 : 0),
      child: Material(
        color: selected ? const Color(0xFF24303A) : const Color(0xFF141A21),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _style = id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(detail, style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
