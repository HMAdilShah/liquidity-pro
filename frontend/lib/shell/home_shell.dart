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
  String _style = 'liquidity';

  static const _desks = [
    ('liquidity', 'Liquidity', 'Sweep and reclaim'),
    ('price', 'Price action', 'Pin bar or engulfing'),
    ('swing', 'Swing trades', 'Pullback to the trend swing'),
  ];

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
            child: HomePage(api: api, style: _style, onStyle: (value) => setState(() => _style = value)),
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
        child: Row(children: tiles.map((tile) => Expanded(child: tile)).toList()),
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
        ],
      ),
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
