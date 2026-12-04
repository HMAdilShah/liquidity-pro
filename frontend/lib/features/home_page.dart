import 'dart:async';

import 'package:flutter/material.dart';

import '../charts/chart_host.dart';
import '../core/api_client.dart';
import '../core/widgets.dart';
import '../notifications/browser_notice.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api});

  final LiquidityApi api;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Map<String, dynamic>? _board;
  Map<String, dynamic>? _chart;
  Map<String, dynamic>? _backtest;
  String? _selected;
  String? _error;
  String? _backtestError;
  String _alertPermission = 'default';
  bool _loading = true;
  bool _testing = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _alertPermission = alertPermission();
    _load();
    _refresh = Timer.periodic(const Duration(seconds: 20), (_) => _load());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    pingAlertWorker();
    try {
      final board = await widget.api.getJson('/api/observer');
      final rows = _rows(board);
      final follow = board['follow'];
      final drawn = board['drawn'];
      final preferred = _selected ??
          (follow is Map ? follow['instrument_id']?.toString() : null) ??
          (drawn is Map ? drawn['instrument_id']?.toString() : null) ??
          (rows.isEmpty ? null : rows.first['instrument_id']?.toString());
      Map<String, dynamic>? chart;
      if (preferred != null) {
        chart = await widget.api.getJson('/api/observer/$preferred?timeframe=M15');
      }
      if (!mounted) return;
      setState(() {
        _board = board;
        _selected = preferred;
        _chart = chart;
        _error = null;
        _loading = false;
        _alertPermission = alertPermission();
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  Future<void> _choose(String id) async {
    setState(() {
      _selected = id;
      _backtest = null;
      _backtestError = null;
    });
    await _load();
  }

  Future<void> _backtestSelected() async {
    final id = _selected;
    if (id == null) return;
    setState(() {
      _testing = true;
      _backtestError = null;
    });
    try {
      final result = await widget.api.postJson('/api/backtests', {
        'instrument_id': id,
        'timeframe': 'M15',
        'spread': 0,
        'slippage': 0,
      });
      if (!mounted) return;
      setState(() => _backtest = result);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _backtestError = error.message);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _enableAlerts() async {
    final permission = await enableBackgroundAlerts();
    if (!mounted) return;
    setState(() => _alertPermission = permission);
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic>? board) {
    return ((board?['rows'] as List?) ?? const []).whereType<Map>().map((row) => row.cast<String, dynamic>()).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _board == null) return const Center(child: CircularProgressIndicator());
    if (_error != null && _board == null) {
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Prices are not loading', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(_error!),
            const SizedBox(height: 12),
            FilledButton(onPressed: _load, child: const Text('Try again')),
          ],
        ),
      );
    }
    final rows = _rows(_board);
    Map<String, dynamic>? shown;
    for (final row in rows) {
      if (row['instrument_id']?.toString() == _selected) shown = row;
    }
    shown ??= (_board?['follow'] as Map?)?.cast<String, dynamic>() ?? (_board?['drawn'] as Map?)?.cast<String, dynamic>();
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        final follow = shown == null ? const <Widget>[] : _follow(shown, (_board?['record'] as Map?)?.cast<String, dynamic>());
        final chart = _chartPanel();
        final tools = _tools(shown, rows);
        if (!wide) {
          return ListView(
            children: [
              ...follow,
              chart,
              const SizedBox(height: 12),
              tools,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 5,
              child: ListView(
                children: [
                  ...follow,
                  chart,
                ],
              ),
            ),
            const SizedBox(width: 16),
            SizedBox(width: 340, child: ListView(children: [tools])),
          ],
        );
      },
    );
  }

  List<Widget> _follow(Map<String, dynamic> shown, Map<String, dynamic>? overall) {
    final action = shown['action']?.toString();
    final ready = action == 'BUY' || action == 'SELL';
    final entry = shown['entry'];
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            ready ? 'Follow ${actionLabel(action)} ${shown['instrument_id']}' : '${shown['instrument_id']} plan',
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
          ),
          StatusPill(label: actionLabel(action), tone: actionTone(action)),
          if ((shown['signal_label'] ?? shown['candle_label']) != null)
            Text('Appeared ${shown['signal_label'] ?? shown['candle_label']}', style: const TextStyle(color: Color(0xFF8B98A5))),
        ],
      ),
      const SizedBox(height: 8),
      Text(shown['plan']?.toString() ?? 'You place this trade yourself. No order is sent.'),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _level('Entry', entry, null, const Color(0xFFD4A853)),
          _level('SL', shown['stop'], entry, const Color(0xFFFF5D73)),
          _level('TP1', shown['tp1'], entry, const Color(0xFF3DD68C)),
          _level('TP2', shown['tp2'], entry, const Color(0xFF7DCEA0)),
          _level('TP3', shown['tp3'], entry, const Color(0xFF5DADE2)),
        ],
      ),
      const SizedBox(height: 12),
      _recordCard(shown['instrument_id']?.toString() ?? '', (shown['record'] as Map?)?.cast<String, dynamic>(), overall),
      const SizedBox(height: 12),
    ];
  }

  Widget _recordCard(String symbol, Map<String, dynamic>? record, Map<String, dynamic>? overall) {
    final item = record ?? const <String, dynamic>{};
    final all = overall ?? const <String, dynamic>{};
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$symbol track record', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _count('Stops hit', item['sl'], const Color(0xFFFF5D73)),
              _count('Targets hit', item['tp'], const Color(0xFF3DD68C)),
              _count('TP1', item['tp1'], const Color(0xFF3DD68C)),
              _count('TP2', item['tp2'], const Color(0xFF7DCEA0)),
              _count('TP3', item['tp3'], const Color(0xFF5DADE2)),
              _count('Still open', item['open'], const Color(0xFFD4A853)),
            ],
          ),
          const SizedBox(height: 8),
          Text('All symbols: ${pretty(all['sl'])} stops hit, ${pretty(all['tp'])} targets hit.'),
          const SizedBox(height: 4),
          const Text('A target is the furthest of TP1, TP2, and TP3 reached before the stop. If one candle touches both, it counts as a stop.'),
        ],
      ),
    );
  }

  Widget _count(String label, Object? value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
        Text(pretty(value ?? 0), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
      ],
    );
  }

  Widget _level(String name, Object? price, Object? entry, Color color) {
    return Container(
      width: 148,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF141A21),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(pretty(price), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          Text(name == 'Entry' ? 'Price' : percentFrom(price, entry), style: TextStyle(color: color)),
        ],
      ),
    );
  }

  Widget _chartPanel() {
    final chart = _chart;
    if (chart == null) {
      return const SizedBox(height: 280, child: Panel(child: Text('No chart for this symbol yet.')));
    }
    return SizedBox(
      height: 520,
      child: Panel(
        padding: EdgeInsets.zero,
        child: StrategyChart(key: ValueKey(_selected), payload: chart),
      ),
    );
  }

  Widget _tools(Map<String, dynamic>? shown, List<Map<String, dynamic>> rows) {
    final metrics = (_backtest?['metrics'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Symbols', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final row in rows)
              ChoiceChip(
                label: Text('${row['instrument_id']}  ${actionLabel(row['action']?.toString())}'),
                selected: row['instrument_id']?.toString() == _selected,
                onSelected: (_) => _choose(row['instrument_id'].toString()),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Backtest ${_selected ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('Runs the same sweep plan on the stored 15-minute prices. If a candle touches the stop and a target, the stop is filled.'),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _testing || _selected == null ? null : _backtestSelected,
                child: Text(_testing ? 'Running' : 'Backtest this symbol'),
              ),
              if (_backtestError != null) ...[
                const SizedBox(height: 8),
                Text(_backtestError!),
              ],
              if (_backtest != null) ...[
                const SizedBox(height: 10),
                Text('Data ${_backtest!['data_status']}'),
                Text('Trades ${pretty(metrics['total_trades'])}    closed ${pretty(metrics['closed_trades'])}'),
                Text('Stops hit ${pretty(metrics['sl_hit'])}    targets hit ${pretty(metrics['tp_hit'])}'),
                Text('TP1 ${pretty(metrics['tp1_hit'])}    TP2 ${pretty(metrics['tp2_hit'])}    TP3 ${pretty(metrics['tp3_hit'])}'),
                Text('Win rate ${_rate(metrics['win_rate'])}    expectancy ${pretty(metrics['expectancy'])}'),
                Text('Net ${pretty(metrics['net_profit'])}    max drawdown ${_rate(metrics['max_drawdown_fraction'])}'),
                if (metrics['ratio_note'] != null) Text(metrics['ratio_note'].toString()),
                for (final note in (_backtest!['assumptions'] as List? ?? const [])) Text(note.toString()),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Alerts', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                _alertPermission == 'granted'
                    ? 'Alerts stay on after you close this tab. Each one names the time, the stop percent, and the target percents.'
                    : 'Allow alerts once. After that, a new signal is delivered even when this tab is closed.',
              ),
              const SizedBox(height: 10),
              if (_alertPermission != 'granted')
                FilledButton(onPressed: _enableAlerts, child: const Text('Allow alerts')),
            ],
          ),
        ),
        if (shown != null) ...[
          const SizedBox(height: 12),
          Text('Last ${pretty(shown['price'])}  ${shown['vendor_symbol'] ?? ''}  ${shown['data_status'] ?? ''}'),
          const SizedBox(height: 4),
          const Text('You place the order. Nothing is sent to a broker.'),
        ],
      ],
    );
  }

  String _rate(Object? value) {
    if (value is! num) return '—';
    final percent = value.abs() <= 1 ? value * 100 : value.toDouble();
    return '${percent.toStringAsFixed(0)}%';
  }
}
