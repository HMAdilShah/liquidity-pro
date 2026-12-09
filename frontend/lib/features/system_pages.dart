import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../charts/chart_host.dart';
import '../core/api_client.dart';
import '../core/widgets.dart';

class InstrumentsPage extends StatelessWidget {
  const InstrumentsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/instruments'),
      builder: (data) {
        final rows = (data['instruments'] as List?) ?? const [];
        return ListView(
          children: [
            const Text('A symbol is executable only after the connected account returns it. Candidates below are unverified.'),
            const SizedBox(height: 12),
            for (final raw in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  child: Builder(
                    builder: (context) {
                      final row = Map<String, dynamic>.from(raw as Map);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${row['id']}  ${row['display_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            children: [
                              StatusPill(label: (row['data_status'] ?? 'unavailable').toString(), tone: row['data_status'] == 'simulated' ? 'sim' : 'muted'),
                              StatusPill(label: row['executable'] == true ? 'executable' : 'not executable', tone: row['executable'] == true ? 'ok' : 'muted'),
                              StatusPill(label: (row['availability'] ?? 'unverified').toString(), tone: 'muted'),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(row['notes']?.toString() ?? ''),
                        ],
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class BrokerPage extends StatefulWidget {
  const BrokerPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<BrokerPage> createState() => _BrokerPageState();
}

class _BrokerPageState extends State<BrokerPage> {
  late Future<Map<String, dynamic>> _future = widget.api.postJson('/api/broker/discover');

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: _future,
      builder: (data) {
        final missing = (data['missing'] as List?) ?? const [];
        return ListView(
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(data['connected'] == true ? 'Connected' : 'Not connected', style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  const Text('Save the API key, account ID, gateway URL, and private key in Settings. This screen only reports whether they are present. Discovery runs after they are saved. The app does not guess a gateway host.'),
                  const SizedBox(height: 8),
                  Text(missing.isEmpty ? 'Credentials are present in the backend environment.' : 'Missing: ${missing.join(', ')}'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () => setState(() => _future = widget.api.postJson('/api/broker/discover')), child: const Text('Check again')),
          ],
        );
      },
    );
  }
}

class RiskPage extends StatefulWidget {
  const RiskPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<RiskPage> createState() => _RiskPageState();
}

class _RiskPageState extends State<RiskPage> {
  late Future<Map<String, dynamic>> _future = widget.api.getJson('/api/risk');

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: _future,
      builder: (data) {
        final risk = (data['risk'] as Map?)?.cast<String, dynamic>() ?? const {};
        return ListView(
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Risk per trade ${(risk['risk_fraction'] as num?) != null ? ((risk['risk_fraction'] as num) * 100).toStringAsFixed(2) : '—'}%'),
                  Text('Maximum ${(risk['max_risk_fraction'] as num?) != null ? ((risk['max_risk_fraction'] as num) * 100).toStringAsFixed(2) : '—'}%'),
                  Text('Daily loss limit ${(risk['daily_loss_fraction'] as num?) != null ? ((risk['daily_loss_fraction'] as num) * 100).toStringAsFixed(2) : '—'}%'),
                  Text('Open positions cap ${risk['max_open_positions']}'),
                  const SizedBox(height: 8),
                  Text(risk['note']?.toString() ?? ''),
                  Text('Kill switch: ${data['kill_switch']}'),
                  Text('Automated execution: ${data['automated_execution']}'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                await widget.api.postJson('/api/risk/kill-switch?enabled=${data['kill_switch'] != true}');
                setState(() => _future = widget.api.getJson('/api/risk'));
              },
              child: Text(data['kill_switch'] == true ? 'Release kill switch' : 'Engage kill switch'),
            ),
          ],
        );
      },
    );
  }
}

class StrategyPage extends StatelessWidget {
  const StrategyPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/strategy'),
      builder: (data) {
        final production = (data['production'] as Map?)?.cast<String, dynamic>() ?? const {};
        return ListView(
          children: [
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Production ${production['version']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('Minimum R ${production['min_rr']}'),
                  Text('Displacement body ${production['displacement_body_atr']} ATR'),
                  Text('Higher-timeframe alignment required: ${production['require_htf_alignment']}'),
                  const SizedBox(height: 8),
                  const Text('Research edits do not change this configuration until you explicitly promote them.'),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class ResearchPage extends StatefulWidget {
  const ResearchPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<ResearchPage> createState() => _ResearchPageState();
}

class _ResearchPageState extends State<ResearchPage> {
  Map<String, dynamic>? _result;
  String? _error;
  bool _approve = false;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const Panel(child: Text('Create a research experiment, inspect sensitivity, then promote only with the approval switch on. Promotion does not arm automated execution.')),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () async {
            try {
              final created = await widget.api.postJson('/api/research/experiments', {'name': 'Minimum R study', 'overrides': {'min_rr': 2}});
              final sensitivity = await widget.api.postJson('/api/research/sensitivity', {'instrument_id': 'XAUUSD', 'parameter': 'min_rr', 'values': [1.2, 1.5, 2.0]});
              setState(() {
                _result = {'experiment': created, 'sensitivity': sensitivity};
                _error = null;
              });
            } on ApiException catch (error) {
              setState(() => _error = error.message);
            }
          },
          child: const Text('Create experiment and run sensitivity'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('I explicitly approve promotion'),
          value: _approve,
          onChanged: (value) => setState(() => _approve = value),
        ),
        OutlinedButton(
          onPressed: _result == null
              ? null
              : () async {
                  final id = (_result!['experiment'] as Map)['id'];
                  final response = await widget.api.postJson('/api/research/promote', {'experiment_id': id, 'approve': _approve, 'notes': 'Approved from the workstation'});
                  setState(() => _result = {..._result!, 'promotion': response});
                },
          child: const Text('Promote'),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
        if (_result != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Panel(child: Text(_result.toString())),
          ),
      ],
    );
  }
}

class NewsPage extends StatelessWidget {
  const NewsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/macro'),
      builder: (data) => Align(
        alignment: Alignment.topLeft,
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('News and macro', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(data['reason']?.toString() ?? 'Unavailable'),
              const Text('Pakistan time is available as a display preference once a real event feed is connected.'),
            ],
          ),
        ),
      ),
    );
  }
}

class AlertsPage extends StatelessWidget {
  const AlertsPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  Widget build(BuildContext context) {
    return RemoteView(
      future: api.getJson('/api/observer?style=all&trail=1'),
      builder: (data) {
        final alerts = ((data['rows'] as List?) ?? const []).where((row) =>
            row is Map &&
            (row['action'] == 'BUY' || row['action'] == 'SELL') &&
            row['order_valid'] == true &&
            row['fresh'] == true).toList();
        if (alerts.isEmpty) {
          return const Panel(child: Text('No alerts. A qualified signal creates one in-app alert and does not repeat it for the same setup.'));
        }
        return ListView(
          children: [
            for (final raw in alerts)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${actionLabel((raw as Map)['action']?.toString())} ${raw['instrument_id'] ?? ''} · appeared ${raw['appeared_label'] ?? ''}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (raw['signal_label'] != null) Text('Candle ${raw['signal_label']}'),
                      Text('Entry ${pretty(raw['entry'])}   SL ${pretty(raw['stop'])}   TP1 ${pretty(raw['tp1'])}'),
                      const SizedBox(height: 6),
                      Text(raw['message']?.toString() ?? ''),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.api, required this.initialUrl, required this.onSave});
  final LiquidityApi api;
  final String initialUrl;
  final ValueChanged<String> onSave;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialUrl);
  final _apiKey = TextEditingController();
  final _accountId = TextEditingController();
  final _gateway = TextEditingController();
  final _privateKey = TextEditingController();
  Map<String, dynamic>? _status;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final status = await widget.api.getJson('/api/settings/exness');
      if (mounted) setState(() => _status = status);
    } on ApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    }
  }

  Future<void> _save({bool clear = false}) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final status = await widget.api.putJson('/api/settings/exness', {
        'api_key': _apiKey.text,
        'account_id': _accountId.text,
        'gateway_url': _gateway.text,
        'private_key': _privateKey.text,
        'clear': clear,
      });
      _apiKey.clear();
      _accountId.clear();
      _gateway.clear();
      _privateKey.clear();
      if (mounted) {
        setState(() {
          _status = status;
          _message = clear ? 'Saved credentials were removed from this computer.' : 'Credentials were saved on this computer. They are not shown again.';
        });
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _apiKey.dispose();
    _accountId.dispose();
    _gateway.dispose();
    _privateKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final present = (_status?['present'] as Map?)?.cast<String, dynamic>() ?? const {};
    return ListView(
      children: [
        const Panel(
          child: Text('Backtesting, replay, and paper trading use the simulated market and work with these fields empty. Live broker data starts only after the four Exness values are saved here and Broker discovery succeeds.'),
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Exness credentials', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusPill(label: present['api_key'] == true ? 'API key saved' : 'API key missing', tone: present['api_key'] == true ? 'ok' : 'muted'),
                  StatusPill(label: present['account_id'] == true ? 'Account saved' : 'Account missing', tone: present['account_id'] == true ? 'ok' : 'muted'),
                  StatusPill(label: present['gateway_url'] == true ? 'Gateway saved' : 'Gateway missing', tone: present['gateway_url'] == true ? 'ok' : 'muted'),
                  StatusPill(label: present['private_key'] == true ? 'Private key saved' : 'Private key missing', tone: present['private_key'] == true ? 'ok' : 'muted'),
                ],
              ),
              const SizedBox(height: 12),
              TextField(controller: _apiKey, obscureText: true, decoration: const InputDecoration(labelText: 'API key identifier', border: OutlineInputBorder())),
              const SizedBox(height: 8),
              TextField(controller: _accountId, decoration: const InputDecoration(labelText: 'Trading account ID', border: OutlineInputBorder())),
              const SizedBox(height: 8),
              TextField(controller: _gateway, decoration: const InputDecoration(labelText: 'Gateway URL from the API or DNS page', border: OutlineInputBorder())),
              const SizedBox(height: 8),
              TextField(
                controller: _privateKey,
                minLines: 3,
                maxLines: 6,
                decoration: const InputDecoration(labelText: 'Private key or secret key', border: OutlineInputBorder(), helperText: 'Hex key from Exness, or your PEM. Cleared from this box after save.'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(onPressed: _busy ? null : () => _save(), child: Text(_busy ? 'Saving' : 'Save credentials')),
                  OutlinedButton(onPressed: _busy ? null : () => _save(clear: true), child: const Text('Remove saved credentials')),
                ],
              ),
              if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Panel(
          child: Text('This web page calls the same address it was opened from. The backend URL below is for the Android app: use the computer\'s LAN address, for example http://192.168.1.20:8741. localhost on the phone points at the phone.'),
        ),
        const SizedBox(height: 12),
        TextField(controller: _controller, decoration: const InputDecoration(labelText: 'Backend URL', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () async {
            final value = _controller.text.trim().replaceAll(RegExp(r'/+$'), '');
            final preferences = await SharedPreferences.getInstance();
            await preferences.setString('api_base', value);
            widget.onSave(value);
          },
          child: const Text('Save backend URL'),
        ),
      ],
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.api});
  final LiquidityApi api;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Map<String, dynamic>? _data;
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
      final data = await widget.api.getJson('/api/dashboard');
      final follow = data['follow'];
      final drawn = data['drawn'];
      final subject = follow is Map ? follow : drawn;
      Map<String, dynamic>? chart;
      if (subject is Map && subject['instrument_id'] != null) {
        chart = await widget.api.getJson('/api/observer/${subject['instrument_id']}?timeframe=M15');
      }
      if (!mounted) return;
      setState(() {
        _data = data;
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
    if (_loading && _data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final data = _data ?? const {};
    final follow = (data['follow'] as Map?)?.cast<String, dynamic>();
    final drawn = (data['drawn'] as Map?)?.cast<String, dynamic>();
    final shown = follow ?? drawn;
    final ready = ((data['ready'] as List?) ?? const []).whereType<Map>().toList();
    final feed = (data['data_feed'] as Map?) ?? const {};
    final broker = (data['broker'] as Map?) ?? const {};
    return ListView(
      children: [
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(_error!)),
        Panel(
          child: shown == null
              ? const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('No signal is ready to follow', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                    SizedBox(height: 8),
                    Text('A buy or sell appears here when the liquidity-sweep plan is complete and the public price is still fresh. You place that order yourself.'),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      follow != null ? (follow['headline']?.toString() ?? 'Follow') : '${shown['instrument_id']} plan on the chart',
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Text(shown['plan']?.toString() ?? ''),
                    const SizedBox(height: 8),
                    Text('Entry ${pretty(shown['entry'])}   SL ${pretty(shown['stop'])}'),
                    Text('TP1 ${pretty(shown['tp1'])}   TP2 ${pretty(shown['tp2'])}   TP3 ${pretty(shown['tp3'])}'),
                    Text('R at TP1 ${pretty(shown['rr1'])}   Last ${pretty(shown['price'])} ${shown['vendor_symbol'] ?? ''}'),
                    const SizedBox(height: 8),
                    Text(follow != null ? 'Orders sent: false. Follow these levels yourself.' : 'Orders sent: false. SL and targets are drawn. This is not a buy or sell yet.'),
                  ],
                ),
        ),
        if (shown != null && _chart != null) ...[
          const SizedBox(height: 12),
          const Text('Gold line is entry. Red line is SL. Green lines are TP1, TP2, and TP3.'),
          const SizedBox(height: 8),
          SizedBox(height: 480, child: Panel(padding: EdgeInsets.zero, child: StrategyChart(key: ValueKey(shown['instrument_id']), payload: _chart!))),
        ],
        if (ready.length > 1) ...[
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Also ready', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final row in ready.skip(1))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text('${row['action']} ${row['instrument_id']}  entry ${pretty(row['entry'])}  stop ${pretty(row['stop'])}  TP1 ${pretty(row['tp1'])}'),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StatusPill(label: broker['connected'] == true ? 'Broker connected' : 'Broker offline', tone: broker['connected'] == true ? 'ok' : 'muted'),
            StatusPill(label: 'Data ${feed['status'] ?? 'unavailable'}', tone: feed['status'] == 'live' ? 'live' : 'sim'),
            StatusPill(label: data['automated_execution'] == true ? 'Auto on' : 'Auto off', tone: data['automated_execution'] == true ? 'bad' : 'ok'),
            StatusPill(label: '${data['qualified'] ?? 0} ready', tone: (data['qualified'] ?? 0) == 0 ? 'muted' : 'buy'),
          ],
        ),
      ],
    );
  }
}
