import 'dart:async';

import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/widgets.dart';
import 'browser_notice.dart';

class SignalNotices extends StatefulWidget {
  const SignalNotices({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<SignalNotices> createState() => _SignalNoticesState();
}

class _SignalNoticesState extends State<SignalNotices> {
  List<Map<String, dynamic>> _alerts = const [];
  final Set<String> _seen = {};
  bool _seeded = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    requestSignalPermission();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await widget.api.getJson('/api/observer?style=all&trail=1');
      final rows = ((data['rows'] as List?) ?? const [])
          .whereType<Map>()
          .map((row) => row.cast<String, dynamic>())
          .where((row) => (row['action'] == 'BUY' || row['action'] == 'SELL') && row['order_valid'] == true && row['fresh'] == true)
          .toList();
      final now = DateTime.now().toUtc();
      for (final row in rows.reversed) {
        final id = row['id']?.toString() ?? '';
        if (id.isEmpty || _seen.contains(id)) continue;
        final appeared = DateTime.tryParse((row['setup_time'] ?? row['candle_time'])?.toString() ?? '')?.toUtc();
        final fresh = appeared != null && now.difference(appeared) < const Duration(minutes: 3);
        _seen.add(id);
        if (!_seeded && !fresh) continue;
        final title = '${actionLabel(row['action']?.toString())} ${row['instrument_id'] ?? ''}'.trim();
        final when = row['appeared_label']?.toString() ?? '';
        showSignalNotice(title, 'Appeared $when. Entry ${pretty(row['entry'])}  SL ${pretty(row['stop'])}  TP1 ${pretty(row['tp1'])}');
      }
      _seeded = true;
      if (!mounted) return;
      setState(() => _alerts = rows);
    } on ApiException {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_alerts.isEmpty) return const SizedBox.shrink();
    final latest = _alerts.take(3);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          for (final alert in latest)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${actionLabel(alert['action']?.toString())} ${alert['instrument_id'] ?? ''} · appeared ${alert['appeared_label'] ?? ''}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (alert['signal_label'] != null) Text('Candle ${alert['signal_label']}'),
                    Text('Entry ${pretty(alert['entry'])}   SL ${pretty(alert['stop'])}   TP1 ${pretty(alert['tp1'])}   TP2 ${pretty(alert['tp2'])}   TP3 ${pretty(alert['tp3'])}'),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
