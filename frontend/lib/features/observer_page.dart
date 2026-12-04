import 'dart:async';

import 'package:flutter/material.dart';

import '../charts/chart_host.dart';
import '../core/api_client.dart';
import '../core/widgets.dart';

class ObserverPage extends StatefulWidget {
  const ObserverPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<ObserverPage> createState() => _ObserverPageState();
}

class _ObserverPageState extends State<ObserverPage> {
  String _instrument = 'XAUUSD';
  String _timeframe = 'M15';
  bool _pinned = false;
  Map<String, dynamic>? _board;
  Map<String, dynamic>? _chart;
  String? _error;
  bool _loading = true;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _load();
    _refresh = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final board = await widget.api.getJson('/api/observer');
      var instrument = _instrument;
      if (!_pinned) {
        final follow = board['follow'];
        if (follow is Map && follow['instrument_id'] is String) {
          instrument = follow['instrument_id'] as String;
        }
      }
      final chart = await widget.api.getJson('/api/observer/$instrument?timeframe=$_timeframe');
      if (!mounted) return;
      setState(() {
        _instrument = instrument;
        _board = board;
        _chart = chart;
        _error = null;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _chart == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final rows = ((_board?['rows'] as List?) ?? const []).whereType<Map>().toList();
    final follow = (_board?['follow'] as Map?)?.cast<String, dynamic>();
    final decision = (_chart?['decision'] as Map?)?.cast<String, dynamic>() ?? const {};
    final quote = (_chart?['quote'] as Map?) ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Panel(
          child: Text(
            follow == null
                ? 'No signal is ready to follow. A buy or sell is shown on the dashboard when the plan is complete and the public price is fresh. ${_board?['instruction'] ?? ''}'
                : '${follow['headline']}. Entry ${pretty(follow['entry'])}, stop ${pretty(follow['stop'])}, TP1 ${pretty(follow['tp1'])}. ${_board?['instruction'] ?? ''}',
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: rows.length,
            separatorBuilder: (context, index) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final row = rows[index];
              final id = row['instrument_id']?.toString() ?? '';
              final selected = id == _instrument;
              return InkWell(
                onTap: () {
                  setState(() {
                    _instrument = id;
                    _pinned = true;
                  });
                  _load();
                },
                child: Container(
                  width: 168,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF12171D),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: selected ? const Color(0xFFD4A853) : const Color(0xFF24303A)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$id  ${row['vendor_symbol'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      const SizedBox(height: 6),
                      StatusPill(label: actionLabel(row['action']?.toString()), tone: actionTone(row['action']?.toString())),
                      const Spacer(),
                      Text('${pretty(row['price'])}  ${row['quote_status'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            DropdownButton<String>(
              value: _timeframe,
              items: const ['M15', 'H4'].map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
              onChanged: (value) {
                setState(() => _timeframe = value ?? _timeframe);
                _load();
              },
            ),
            StatusPill(label: actionLabel(decision['action']?.toString()), tone: actionTone(decision['action']?.toString())),
            StatusPill(
              label: (quote['status'] ?? _chart?['data_status'] ?? 'unavailable').toString().toUpperCase(),
              tone: quote['status'] == 'live' ? 'live' : 'sim',
            ),
            Text('Last ${pretty(quote['price'])}  ${quote['vendor_symbol'] ?? ''}'),
          ],
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!)),
        const SizedBox(height: 8),
        Expanded(
          child: _chart == null
              ? const Center(child: Text('Waiting for the first closed candles.'))
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final stacked = constraints.maxWidth < 980;
                    final chart = Panel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.fromLTRB(12, 12, 12, 6),
                            child: Text('Gold entry, red stop, green targets, white last price. Blue and purple lines are untouched liquidity. Arrows mark sweeps and the signal.'),
                          ),
                          Expanded(
                            child: StrategyChart(
                              key: ValueKey('$_instrument-$_timeframe'),
                              payload: _chart!,
                            ),
                          ),
                        ],
                      ),
                    );
                    final side = _SignalCard(chart: _chart!, decision: decision);
                    if (stacked) {
                      return ListView(
                        children: [
                          SizedBox(height: constraints.maxHeight < 520 ? 360 : constraints.maxHeight * 0.62, child: chart),
                          const SizedBox(height: 12),
                          side,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(flex: 3, child: chart),
                        const SizedBox(width: 12),
                        Expanded(child: SingleChildScrollView(child: side)),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SignalCard extends StatelessWidget {
  const _SignalCard({required this.chart, required this.decision});
  final Map<String, dynamic> chart;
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
              Text(chart['instruction']?.toString() ?? ''),
              const SizedBox(height: 8),
              Text('Entry ${pretty(decision['entry'])}   Stop ${pretty(decision['stop'])}'),
              if ((decision['levels'] as Map?)?['sweep_extreme'] != null)
                Text('Sweep ${pretty((decision['levels'] as Map)['sweep_extreme'])}   Reclaim ${pretty((decision['levels'] as Map)['reclaim'])}'),
              Text('TP1 ${pretty(decision['tp1'])}   TP2 ${pretty(decision['tp2'])}   TP3 ${pretty(decision['tp3'])}'),
              Text('R at TP1 ${pretty(decision['rr1'])}   Score ${pretty(decision['score'])}'),
              const SizedBox(height: 8),
              const Text('Orders sent: false. The score is a rules checklist, not a probability.'),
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
