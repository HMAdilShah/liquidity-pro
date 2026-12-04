import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/widgets.dart';

class PositionsPage extends StatelessWidget {
  const PositionsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/execution/orders'),
      builder: (data) {
        final orders = (data['orders'] as List?) ?? const [];
        return ListView(
          children: [
            const Panel(child: Text('Live orders appear here only after the broker accepts them. An empty list means nothing has been submitted. Automated execution stays off until it is armed in this process.')),
            const SizedBox(height: 12),
            if (orders.isEmpty) const Panel(child: Text('No live orders.')),
            for (final raw in orders)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(child: Text('${(raw as Map)['instrument_id']}  ${raw['state']}  filled ${raw['filled']}')),
              ),
          ],
        );
      },
    );
  }
}

class PaperPage extends StatefulWidget {
  const PaperPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<PaperPage> createState() => _PaperPageState();
}

class _PaperPageState extends State<PaperPage> {
  Map<String, dynamic>? _result;
  Map<String, dynamic>? _quotes;
  String? _error;
  bool _busy = false;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _loadQuotes();
    _refresh = Timer.periodic(const Duration(seconds: 20), (_) => _loadQuotes());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _loadQuotes() async {
    try {
      final quotes = await widget.api.getJson('/api/quotes');
      if (mounted) setState(() => _quotes = quotes);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _market(String instrument, String side) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.postJson('/api/paper/market', {'instrument_id': instrument, 'side': side, 'volume': 0.01});
      setState(() => _result = result);
    } on ApiException catch (error) {
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.postJson('/api/paper/XAUUSD');
      setState(() => _result = result);
    } on ApiException catch (error) {
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final trades = (_result?['trades'] as List?) ?? const [];
    return ListView(
      children: [
        const Panel(child: Text('Paper orders use the public price feed and are never sent to Exness. If that feed is quiet, the historical cycle below still runs on stored candles. No price is invented.')),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_quotes == null ? 'Waiting for prices' : 'Prices ${_quotes!['status']} from ${_quotes!['source']}'),
              const SizedBox(height: 8),
              Text((_quotes?['note'] ?? '').toString()),
              const SizedBox(height: 8),
              for (final raw in ((_quotes?['quotes'] as List?) ?? const []))
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text('${(raw as Map)['instrument_id']}  ${pretty(raw['price'])}  ${raw['vendor_symbol']}  ${raw['status']}'),
                ),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(onPressed: _busy ? null : () => _market('XAUUSD', 'buy'), child: const Text('Paper buy gold')),
                  OutlinedButton(onPressed: _busy ? null : () => _market('XAUUSD', 'sell'), child: const Text('Paper sell gold')),
                  OutlinedButton(onPressed: _busy ? null : () => _market('EURUSD', 'buy'), child: const Text('Paper buy EURUSD')),
                  OutlinedButton(onPressed: _busy ? null : () => _market('BTCUSD', 'buy'), child: const Text('Paper buy BTC')),
                  TextButton(onPressed: _loadQuotes, child: const Text('Refresh prices')),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _run, child: Text(_busy ? 'Running' : 'Run stored-candle paper cycle')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
        const SizedBox(height: 12),
        if (_result != null)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusPill(
                  label: (_result!['status'] ?? 'SIMULATED').toString(),
                  tone: _result!['status'] == 'FILLED'
                      ? 'ok'
                      : _result!['status'] == 'REJECTED'
                          ? 'bad'
                          : 'sim',
                ),
                const SizedBox(height: 8),
                Text('Broker submitted: ${_result!['broker_submitted']}'),
                if (_result!['price'] != null) Text('Paper price ${pretty(_result!['price'])} ${_result!['vendor_symbol'] ?? ''}'),
                if (_result!['note'] != null) Text(_result!['note'].toString()),
                if (_result!.containsKey('trades')) Text('Trades: ${trades.length}'),
                for (final raw in trades.take(5))
                  Text('${(raw as Map)['direction']} entry ${pretty(raw['strategy_entry'])} status ${raw['status']}'),
              ],
            ),
          ),
      ],
    );
  }
}

class BacktestPage extends StatefulWidget {
  const BacktestPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<BacktestPage> createState() => _BacktestPageState();
}

class _BacktestPageState extends State<BacktestPage> {
  Map<String, dynamic>? _result;
  String? _error;
  bool _busy = false;

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.postJson('/api/backtests', {'instrument_id': 'XAUUSD', 'timeframe': 'M15', 'spread': 0.2, 'slippage': 0.02});
      setState(() => _result = result);
    } on ApiException catch (error) {
      setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final metrics = (_result?['metrics'] as Map?)?.cast<String, dynamic>() ?? const {};
    return ListView(
      children: [
        const Panel(child: Text('Backtests use the same strategy session as the chart and run with no Exness credentials. A result on simulated candles is not evidence of future profit. If a candle touches both stop and target, the stop is filled.')),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _run, child: Text(_busy ? 'Running' : 'Backtest XAUUSD M15')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
        if (_result != null) ...[
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Data ${ _result!['data_status']}'),
                Text('Trades ${pretty(metrics['total_trades'])}  closed ${pretty(metrics['closed_trades'])}'),
                Text('Win rate ${pretty(metrics['win_rate'])}  expectancy ${pretty(metrics['expectancy'])}'),
                Text('Net ${pretty(metrics['net_profit'])}  max drawdown ${pretty(metrics['max_drawdown_fraction'])}'),
                Text(metrics['ratio_note']?.toString() ?? ''),
                const SizedBox(height: 8),
                for (final warning in (_result!['warnings'] as List? ?? const [])) Text(warning.toString()),
                for (final note in (_result!['assumptions'] as List? ?? const [])) Text(note.toString()),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class ReplayPage extends StatefulWidget {
  const ReplayPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> {
  final _controller = TextEditingController();
  Map<String, dynamic>? _result;
  String? _error;

  Future<void> _run() async {
    try {
      final body = <String, dynamic>{'instrument_id': 'XAUUSD', 'timeframe': 'M15'};
      final asOf = _controller.text.trim();
      if (asOf.isNotEmpty) body['as_of'] = asOf;
      final result = await widget.api.postJson('/api/replay', body);
      setState(() {
        _result = result;
        _error = null;
      });
    } on ApiException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const Panel(child: Text('Replay uses only candles that had opened by the selected time, and only higher-timeframe candles that had already closed.')),
        const SizedBox(height: 12),
        TextField(
          controller: _controller,
          decoration: const InputDecoration(labelText: 'As of, UTC', helperText: 'Leave empty to replay the newest stored candle. Example: 2026-01-05T21:45:00+00:00', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _run, child: const Text('Replay XAUUSD')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
        if (_result != null) ...[
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusPill(label: actionLabel(_result!['action']?.toString()), tone: actionTone(_result!['action']?.toString())),
                const SizedBox(height: 8),
                Text('Data ${_result!['data_status']} at ${_result!['data_timestamp']}'),
                for (final line in (_result!['explanation'] as List? ?? const [])) Text(line.toString()),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class JournalPage extends StatelessWidget {
  const JournalPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/journal'),
      builder: (data) {
        final entries = (data['entries'] as List?) ?? const [];
        return ListView(
          children: [
            Text(data['separation']?.toString() ?? ''),
            const SizedBox(height: 12),
            if (entries.isEmpty) const Panel(child: Text('No journal rows yet. A paper cycle writes simulated entries here. Backtests stay on the analytics page.')),
            for (final raw in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(child: Text('${(raw as Map)['source']} ${raw['instrument_id']} ${raw['direction']} entry ${pretty(raw['entry'])}  ${raw['notes'] ?? ''}')),
              ),
          ],
        );
      },
    );
  }
}

class AnalyticsPage extends StatelessWidget {
  const AnalyticsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/analytics'),
      builder: (data) {
        final backtests = (data['backtests'] as List?) ?? const [];
        final journal = (data['journal'] as List?) ?? const [];
        return ListView(
          children: [
            Text(data['note']?.toString() ?? ''),
            const SizedBox(height: 12),
            Panel(child: Text('Backtest runs: ${backtests.length}\nJournal rows: ${journal.length}')),
          ],
        );
      },
    );
  }
}
