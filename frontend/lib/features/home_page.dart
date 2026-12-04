import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  bool _trail = true;
  bool _heardReady = false;
  final Set<String> _heard = {};
  final Set<String> _dismissed = {};
  List<Map<String, dynamic>> _sticky = const [];
  Map<String, String> _todoStatus = {};
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _alertPermission = alertPermission();
    _loadTodo();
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
      final trail = _trail ? '1' : '0';
      final board = await widget.api.getJson('/api/observer?trail=$trail');
      final rows = _rows(board);
      _noticeReady(rows);
      _dropExpired(rows);
      final follow = board['follow'];
      final drawn = board['drawn'];
      final preferred = _selected ??
          (follow is Map ? follow['instrument_id']?.toString() : null) ??
          (drawn is Map ? drawn['instrument_id']?.toString() : null) ??
          (rows.isEmpty ? null : rows.first['instrument_id']?.toString());
      Map<String, dynamic>? chart;
      if (preferred != null) {
        chart = await widget.api.getJson('/api/observer/$preferred?timeframe=M15&trail=$trail');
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
        'trail': _trail,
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

  String _tradeId(Map<String, dynamic> row) => '${row['instrument_id']}:${row['action']}:${row['setup_time'] ?? row['entry']}';

  void _noticeReady(List<Map<String, dynamic>> rows) {
    var play = false;
    final sticky = <Map<String, dynamic>>[];
    for (final row in rows) {
      final action = row['action']?.toString();
      if (action != 'BUY' && action != 'SELL') continue;
      if (row['fresh'] != true) continue;
      final id = _tradeId(row);
      if (!_dismissed.contains(id)) sticky.add(row);
      if (_heard.contains(id)) continue;
      _heard.add(id);
      play = true;
    }
    _sticky = sticky;
    if (_heardReady && play) playReadySound();
    _heardReady = true;
  }

  Future<void> _loadTodo() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('trade-todo');
    if (!mounted || raw == null || raw.isEmpty) {
      _prefsHold = prefs;
      return;
    }
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      final next = decoded.map((key, value) => MapEntry(key.toString(), value.toString()));
      if (_board != null) {
        final keep = _rows(_board).where(_orderStillValid).map(_tradeId).toSet();
        next.removeWhere((id, _) => !keep.contains(id));
      }
      setState(() => _todoStatus = next);
    }
    _prefsHold = prefs;
  }

  bool _orderStillValid(Map<String, dynamic> row) {
    final action = row['action']?.toString();
    if (action != 'BUY' && action != 'SELL') return false;
    if (row['entry'] == null || row['stop'] == null) return false;
    if (row['fresh'] == false) return false;
    if (row['order_valid'] == false) return false;
    return true;
  }

  void _dropExpired(List<Map<String, dynamic>> rows) {
    final keep = rows.where(_orderStillValid).map(_tradeId).toSet();
    final before = _todoStatus.length;
    _todoStatus.removeWhere((id, _) => !keep.contains(id));
    if (before != _todoStatus.length) {
      _prefsHold?.setString('trade-todo', jsonEncode(_todoStatus));
    }
  }

  SharedPreferences? _prefsHold;

  Future<void> _setTodo(String id, String status) async {
    setState(() => _todoStatus[id] = status);
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setString('trade-todo', jsonEncode(_todoStatus));
  }

  Future<void> _copyLevel(String name, Object? price) async {
    final text = _copyPrice(price);
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(duration: const Duration(milliseconds: 900), content: Text('$name $text copied')),
    );
  }

  String _copyPrice(Object? value) {
    if (value is! num) return '';
    final abs = value.abs();
    final digits = abs >= 100 ? 2 : abs >= 10 ? 3 : 5;
    return value.toStringAsFixed(digits);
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
        final tools = _tools(shown);
        final pairs = _pairGrid(rows, wide);
        if (!wide) {
          return ListView(
            children: [
              _alertBanner(),
              pairs,
              const SizedBox(height: 12),
              ...follow,
              chart,
              const SizedBox(height: 12),
              tools,
              const SizedBox(height: 16),
              _todoList(rows),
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
                  _alertBanner(),
                  pairs,
                  const SizedBox(height: 12),
                  ...follow,
                  chart,
                  const SizedBox(height: 16),
                  _todoList(rows),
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
            ready ? 'Ready to place ${actionLabel(action)} ${shown['instrument_id']}' : '${shown['instrument_id']} plan',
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
    return InkWell(
      onTap: price == null ? null : () => _copyLevel(name, price),
      child: Container(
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
            Text(name == 'Entry' ? 'Tap to copy' : percentFrom(price, entry), style: TextStyle(color: color)),
          ],
        ),
      ),
    );
  }

  Widget _alertBanner() {
    if (_sticky.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          for (final row in _sticky)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Ready to place ${actionLabel(row['action']?.toString())} ${row['instrument_id']} · Entry ${pretty(row['entry'])} · SL ${pretty(row['stop'])} ${percentFrom(row['stop'], row['entry'])}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Dismiss',
                      onPressed: () => setState(() {
                        final id = _tradeId(row);
                        _dismissed.add(id);
                        _sticky = _sticky.where((item) => _tradeId(item) != id).toList();
                      }),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _todoList(List<Map<String, dynamic>> rows) {
    final available = rows.where(_orderStillValid).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Trade list', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        const Text('Tap a price to copy it. Mark what you have done. A trade leaves this list when its order time is out.'),
        const SizedBox(height: 8),
        if (available.isEmpty) const Panel(child: Text('No order is still valid. An expired trade is taken off this list.')),
        for (final row in available) _todoCard(row),
      ],
    );
  }

  Widget _todoCard(Map<String, dynamic> row) {
    final id = _tradeId(row);
    final status = _todoStatus[id] ?? 'open';
    final entry = row['entry'];
    final stop = row['stop'];
    final tp1 = row['tp1'];
    final activeStop = status == 'tp2' ? tp1 : status == 'tp1' ? entry : stop;
    final activeLabel = status == 'tp2' ? 'SL now, trailed to TP1' : status == 'tp1' ? 'SL now, trailed to entry' : 'SL now';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${row['instrument_id']}  ${actionLabel(row['action']?.toString())}', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _miniCopy('Entry', entry),
                _miniCopy('SL', stop),
                _miniCopy('TP1', tp1),
                _miniCopy('TP2', row['tp2']),
                _miniCopy('TP3', row['tp3']),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _statusChip(id, status, 'open', 'Not placed'),
                _statusChip(id, status, 'placed', 'Order placed'),
                _statusChip(id, status, 'tp1', 'TP1 done'),
                _statusChip(id, status, 'tp2', 'Target TP2'),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0E1318),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF24303A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$activeLabel  ${pretty(activeStop)}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('After TP1, move SL to entry ${pretty(entry)}'),
                  Text('After TP2, move SL to TP1 ${pretty(tp1)} and aim at TP3 ${pretty(row['tp3'])}'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniCopy(String name, Object? price) {
    return InkWell(
      onTap: price == null ? null : () => _copyLevel(name, price),
      child: Text('$name ${pretty(price)}', style: const TextStyle(decoration: TextDecoration.underline)),
    );
  }

  Widget _statusChip(String id, String current, String value, String label) {
    final selected = current == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => _setTodo(id, value),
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
        child: StrategyChart(key: ValueKey('$_selected-$_trail'), payload: chart),
      ),
    );
  }

  Widget _pairGrid(List<Map<String, dynamic>> rows, bool wide) {
    final ready = rows.where((row) => row['action'] == 'BUY' || row['action'] == 'SELL').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$ready ready to place · ${rows.length} pairs', style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          _board?['weekend'] == true
              ? 'Weekend session. XAUUSD247 is the gold price that keeps printing. COMEX gold may be closed.'
              : 'XAUUSD247 stays on the board for the weekend. A buy or sell plays a sound.',
          style: const TextStyle(color: Color(0xFF8B98A5)),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final row in rows)
              SizedBox(
                width: wide ? 168 : 148,
                child: InkWell(
                  onTap: () => _choose(row['instrument_id'].toString()),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: row['instrument_id']?.toString() == _selected ? const Color(0xFF24303A) : const Color(0xFF141A21),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: row['action'] == 'BUY' ? const Color(0xFF3DD68C) : row['action'] == 'SELL' ? const Color(0xFFFF5D73) : const Color(0xFF24303A)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${row['instrument_id']}  ${actionLabel(row['action']?.toString())}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                        Text('SL ${percentFrom(row['stop'], row['entry'])}  TP1 ${percentFrom(row['tp1'], row['entry'])}', style: const TextStyle(fontSize: 11, color: Color(0xFF8B98A5))),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _tools(Map<String, dynamic>? shown) {
    final metrics = (_backtest?['metrics'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Move the stop after TP1', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('Once TP1 is hit, the stop moves to entry. Once TP2 is hit, the stop moves to TP1, so the trade can still reach TP3.'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Trail the stop'),
                value: _trail,
                onChanged: (value) {
                  setState(() => _trail = value);
                  _load();
                },
              ),
              if (shown?['trail'] != null) Text(shown!['trail'].toString()),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Backtest ${_selected ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(_trail
                  ? 'The stop moves after TP1, then again after TP2. If one candle touches the stop and a target, it counts as a stop.'
                  : 'The first target closes the trade. If one candle touches the stop and a target, it counts as a stop.'),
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
                Text('\$1,000 becomes ${pretty(metrics['account_end'])} after these trades'),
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
                    ? 'A ready buy or sell plays a sound and stays on after you close this tab.'
                    : 'Allow alerts once. A ready buy or sell then plays a sound, including after this tab is closed.',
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
