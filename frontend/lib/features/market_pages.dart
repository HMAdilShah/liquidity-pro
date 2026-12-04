import 'dart:async';

import 'package:flutter/material.dart';

import '../charts/chart_host.dart';
import '../core/api_client.dart';
import '../core/widgets.dart';

class ChartsPage extends StatefulWidget {
  const ChartsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<ChartsPage> createState() => _ChartsPageState();
}

class _ChartsPageState extends State<ChartsPage> {
  String _instrument = 'XAUUSD';
  String _timeframe = 'M15';
  late Future<Map<String, dynamic>> _future = _load();
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _future = _load());
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() => widget.api.getJson('/api/charts/$_instrument?timeframe=$_timeframe');

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<String>(
              value: _instrument,
              items: const ['XAUUSD', 'EURUSD', 'BTCUSD'].map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
              onChanged: (value) => setState(() {
                _instrument = value ?? _instrument;
                _future = _load();
              }),
            ),
            DropdownButton<String>(
              value: _timeframe,
              items: const ['M15', 'H4'].map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
              onChanged: (value) => setState(() {
                _timeframe = value ?? _timeframe;
                _future = _load();
              }),
            ),
            const Text('The chart uses the newest stored feed. A public price is labeled with its source and is not an Exness quote.'),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: RemoteView(
            future: _future,
            builder: (data) {
              final decision = (data['decision'] as Map?)?.cast<String, dynamic>() ?? const {};
              return LayoutBuilder(
                builder: (context, constraints) {
                  final stacked = constraints.maxWidth < 980;
                  final chart = Panel(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              StatusPill(label: (data['data_status'] ?? 'unavailable').toString().toUpperCase(), tone: data['data_status'] == 'simulated' ? 'sim' : 'muted'),
                              StatusPill(label: actionLabel(decision['action']?.toString()), tone: actionTone(decision['action']?.toString())),
                              Text('Source ${data['source'] ?? 'unavailable'}'),
                            ],
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Text('Legend: candles and volume from the backend. Gold entry, red stop, green targets. Blue and purple lines are untouched buy-side and sell-side liquidity. Markers are sweep and structure events.'),
                        ),
                        Expanded(child: StrategyChart(payload: data)),
                      ],
                    ),
                  );
                  final side = _DecisionPanel(decision: decision);
                  if (stacked) {
                    return ListView(
                      children: [
                        SizedBox(height: constraints.maxHeight < 520 ? 360 : constraints.maxHeight * 0.62, child: chart),
                        const SizedBox(height: 12),
                        side,
                      ],
                    );
                  }
                  return Row(children: [Expanded(flex: 3, child: chart), const SizedBox(width: 12), Expanded(child: SingleChildScrollView(child: side))]);
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DecisionPanel extends StatelessWidget {
  const _DecisionPanel({required this.decision});
  final Map<String, dynamic> decision;

  @override
  Widget build(BuildContext context) {
    final reasons = (decision['rejection_reasons'] as List?) ?? const [];
    final explanation = (decision['explanation'] as List?) ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(actionLabel(decision['action']?.toString()), style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text('Entry ${pretty(decision['entry'])}   Stop ${pretty(decision['stop'])}'),
              Text('TP1 ${pretty(decision['tp1'])}   TP2 ${pretty(decision['tp2'])}   TP3 ${pretty(decision['tp3'])}'),
              Text('R at TP1 ${pretty(decision['rr1'])}   Score ${pretty(decision['score'])}'),
              const SizedBox(height: 8),
              const Text('The score is a rules checklist, not a probability.'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Why', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final line in explanation) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(line.toString())),
              for (final reason in reasons)
                Text((reason as Map)['message']?.toString() ?? '', style: const TextStyle(color: Color(0xFFFFB4BE))),
            ],
          ),
        ),
      ],
    );
  }
}

class ScannerPage extends StatelessWidget {
  const ScannerPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/scanner'),
      builder: (data) {
        final rows = (data['results'] as List?) ?? const [];
        return ListView(
          children: [
            Text('${data['qualified'] ?? 0} qualified. Unqualified rows stay visible and are not presented as trades.'),
            const SizedBox(height: 12),
            for (final raw in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  child: _ScanRow(row: Map<String, dynamic>.from(raw as Map)),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ScanRow extends StatelessWidget {
  const _ScanRow({required this.row});
  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${row['instrument_id']}  ${row['display_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(row['reason']?.toString() ?? row['data_status']?.toString() ?? ''),
            ],
          ),
        ),
        StatusPill(label: (row['data_status'] ?? 'unavailable').toString(), tone: row['data_status'] == 'simulated' ? 'sim' : 'muted'),
        const SizedBox(width: 8),
        StatusPill(label: actionLabel(row['action']?.toString()), tone: actionTone(row['action']?.toString())),
      ],
    );
  }
}

class LiquidityPage extends StatelessWidget {
  const LiquidityPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/liquidity/XAUUSD'),
      builder: (data) {
        final levels = (data['levels'] as List?) ?? const [];
        final watch = (data['forced_watch'] as Map?)?.cast<String, dynamic>() ?? const {};
        return ListView(
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Forced-sell / forced-buy watch', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(watch['label']?.toString() ?? ''),
                  Text('Evidence: ${watch['evidence'] ?? 'unavailable'}'),
                  Text('Orders submitted: ${watch['orders_submitted']}'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final raw in levels.take(12))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  child: Text('${(raw as Map)['side']}  ${pretty(raw['price'])}  ${raw['source']}  touched ${raw['touches']}  swept ${raw['swept']}'),
                ),
              ),
          ],
        );
      },
    );
  }
}

class SignalsPage extends StatelessWidget {
  const SignalsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/scanner'),
      builder: (data) {
        final rows = ((data['results'] as List?) ?? const []).where((row) => row['qualified'] == true).toList();
        if (rows.isEmpty) {
          return const Panel(child: Text('No qualified BUY or SELL is active. Waiting and no-trade results are intentionally excluded from this list.'));
        }
        return ListView(
          children: [
            for (final raw in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(child: Text('${raw['instrument_id']} ${actionLabel(raw['action']?.toString())}  entry ${pretty(raw['entry'])}  stop ${pretty(raw['stop'])}  data ${raw['data_status']}')),
              ),
          ],
        );
      },
    );
  }
}
