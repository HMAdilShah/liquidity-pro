import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/install_app.dart';
import '../core/watch_mode.dart';
import '../features/home_page.dart';
import '../notifications/browser_notice.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.baseUrl, required this.onBaseUrl});

  final String baseUrl;
  final ValueChanged<String> onBaseUrl;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  String _style = 'home';
  final Map<String, bool> _enabled = {
    'liquidity': true,
    'price': true,
    'swing': true,
    'breakout': true,
    'trendline': true,
    'position': true,
    'stoplevel': true,
    'smc': true,
  };
  bool _weekendSession = true;
  bool _chartVisible = true;
  bool _alwaysOn = false;
  String _watchNote = '';
  String _sound = 'siren';
  String _trendlineTf = 'M15';
  static const _trendlineFrames = ['M5', 'M15', 'M30', 'H1', 'H4', 'D1'];
  String _navMode = 'desks';
  String _pairQuery = '';
  List<Map<String, dynamic>> _pairRows = const [];
  Map<String, dynamic>? _pairSignal;
  Timer? _pairRefresh;

  static const _sounds = [
    ('siren', 'Siren', 'Long airport-style danger alarm'),
    ('bell', 'Bell', 'One long bell'),
    ('rise', 'Rise', 'Three notes going up'),
    ('chime', 'Chime', 'Two clear notes'),
    ('knock', 'Knock', 'Two soft taps'),
    ('calm', 'Calm', 'A quiet pair of tones'),
    ('mute', 'Mute', 'No alert sound'),
  ];

  static const _homeDesk = ('home', 'Home', 'All enabled desks and symbols');

  static const _strategyDesks = <(String, String, String)>[
    ('liquidity', 'Liquidity', 'Sweep and reclaim'),
    ('price', 'Price action', 'Engulfing after a push'),
    ('swing', 'Swing trades', 'Pullback to the trend swing'),
    ('breakout', 'Breakout', 'Compression then displacement'),
    ('trendline', 'Trendline', 'Close through the pivot line'),
    ('position', 'Position trades', '3–6 month EMA20 hold'),
    ('stoplevel', 'Stop entry', '4-hour sweep, stop one range past it'),
    ('smc', 'SMC BOS pullback', 'Weekly and daily bias, order-block pullback'),
  ];

  List<(String, String, String)> get _desks => [_homeDesk, ..._strategyDesks];

  @override
  void initState() {
    super.initState();
    _loadEnabled();
    _loadPairRadar();
    _pairRefresh = Timer.periodic(const Duration(seconds: 8), (_) => _loadPairRadar());
  }

  @override
  void dispose() {
    _pairRefresh?.cancel();
    super.dispose();
  }

  String get _pairBookParam {
    final match = RegExp(r'/(focus2|wide1|wide2|focus)(/|$)').firstMatch(Uri.base.path);
    final book = match?.group(1);
    return book == null ? '' : '&book=$book';
  }

  Future<void> _loadPairRadar() async {
    try {
      final api = LiquidityApi(widget.baseUrl);
      final data = await api.getJson(
        '/api/observer?style=all&trail=1&shadow=0&tl_tf=$_trendlineTf$_pairBookParam',
        timeout: const Duration(seconds: 30),
      );
      final rows = ((data['rows'] as List?) ?? const [])
          .whereType<Map>()
          .map((row) => row.cast<String, dynamic>())
          .where((row) =>
              row['instrument_id'] != null &&
              row['action']?.toString() != 'NO_TRADE')
          .toList();
      if (!mounted) return;
      setState(() => _pairRows = rows);
    } catch (_) {
      // Keep the last pair radar visible during a public-price refresh failure.
    }
  }

  Future<void> _loadEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final savedSound = prefs.getString('alert-sound');
    if (savedSound != null && _sounds.any((sound) => sound.$1 == savedSound)) {
      _sound = savedSound;
    }
    _weekendSession = prefs.getBool('weekend-session') ?? true;
    _chartVisible = prefs.getBool('chart-visible') ?? true;
    _alwaysOn = prefs.getBool('always-on-watch') ?? false;
    final savedTf = prefs.getString('trendline-tf');
    if (savedTf != null && _trendlineFrames.contains(savedTf)) _trendlineTf = savedTf;
    final raw = prefs.getString('desk-enabled');
    if (!mounted) return;
    if (raw == null || raw.isEmpty) {
      setState(() {});
      if (_alwaysOn) await _applyAlwaysOn(true, persist: false);
      return;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      if (mounted) setState(() {});
      if (_alwaysOn) await _applyAlwaysOn(true, persist: false);
      return;
    }
    setState(() {
      for (final desk in _strategyDesks) {
        final value = decoded[desk.$1];
        if (value is bool) _enabled[desk.$1] = value;
      }
    });
    if (_alwaysOn) await _applyAlwaysOn(true, persist: false);
  }

  Future<void> _setEnabled(String id, bool value) async {
    setState(() {
      _enabled[id] = value;
      if (!value && _style == id) {
        _style = 'home';
      }
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('desk-enabled', jsonEncode(_enabled));
  }

  Set<String> get _enabledStyles => {for (final entry in _enabled.entries) if (entry.value) entry.key};

  Future<void> _setWeekendSession(bool value) async {
    setState(() => _weekendSession = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('weekend-session', value);
  }

  Future<void> _setChartVisible(bool value) async {
    setState(() => _chartVisible = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('chart-visible', value);
  }

  Future<void> _setSound(String id) async {
    setState(() => _sound = id);
    if (id != 'mute') playReadySound(id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('alert-sound', id);
  }

  Future<void> _applyAlwaysOn(bool value, {bool persist = true}) async {
    Map<String, Object?> status;
    if (value) {
      await enableBackgroundAlerts();
      status = await startAlwaysOnWatch();
    } else {
      status = stopAlwaysOnWatch();
    }
    final permission = status['permission']?.toString() ?? 'default';
    final awake = status['awake'] == true;
    final standalone = status['standalone'] == true;
    final note = !value
        ? 'Always-on watch is off.'
        : permission != 'granted'
            ? 'Turn on Allow alerts, keep LiquidityPro open, and stop the laptop from sleeping.'
            : awake
                ? (standalone
                    ? 'Watching. Desk is installed, screen wake lock is on, checks every 8s.'
                    : 'Watching. Install on Mac and keep this window open; also stop laptop sleep.')
                : 'Watching checks are on, but wake lock needs this window visible. Keep LiquidityPro open and stop laptop sleep.';
    if (!mounted) return;
    setState(() {
      _alwaysOn = value;
      _watchNote = note;
    });
    if (persist) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('always-on-watch', value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = LiquidityApi(widget.baseUrl);
    return Scaffold(
      appBar: AppBar(
        title: Text(_desks.firstWhere((desk) => desk.$1 == _style, orElse: () => _homeDesk).$2),
        actions: [
          IconButton(
            tooltip: _sound == 'mute' ? 'Unmute' : 'Mute',
            onPressed: () => _setSound(_sound == 'mute' ? 'siren' : 'mute'),
            icon: Icon(_sound == 'mute' ? Icons.volume_off : Icons.volume_up_outlined),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(child: Text('Follow the plan. You place the trade.')),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final page = Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: HomePage(
              api: api,
              style: _style,
              enabled: _enabledStyles,
              weekendSession: _weekendSession,
              chartVisible: _chartVisible,
              alertSound: _sound,
              trendlineTf: _trendlineTf,
              pairSignal: _pairSignal,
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
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            initiallyExpanded: false,
            title: const Text('Desks & settings', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            children: [
              Column(
                children: [
                  _navModeTabs(compact: true),
                  const SizedBox(height: 8),
                  if (_navMode == 'pairs')
                    _pairRadar(compact: true)
                  else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: tiles.map((tile) => SizedBox(width: (MediaQuery.sizeOf(context).width - 36) / 2, child: tile)).toList(),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 0,
                    children: [
                      for (final desk in _strategyDesks)
                        SizedBox(width: (MediaQuery.sizeOf(context).width - 36) / 2, child: _deskSwitch(desk.$1, desk.$2, compact: true)),
                    ],
                  ),
                  _weekendSwitch(compact: true),
                  _chartSwitch(compact: true),
                  _alwaysOnSwitch(compact: true),
                  _soundPicker(),
                  _trendlineFramePicker(),
                  if (kIsWeb) _appDownloads(),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return Container(
      width: 220,
      color: const Color(0xFF081827),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
        children: [
          _navModeTabs(compact: false),
          const SizedBox(height: 12),
          if (_navMode == 'pairs')
            _pairRadar(compact: false)
          else ...[
            const Text('Desks', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            ...tiles,
            const SizedBox(height: 8),
          ],
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              title: const Text('Settings', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Desks, weekend, chart, sound', style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12)),
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Turn a desk off and its trades stop. Home still lists every desk that stays on.', style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12)),
                ),
                const SizedBox(height: 8),
                for (final desk in _strategyDesks) _deskSwitch(desk.$1, desk.$2),
                _weekendSwitch(),
                _chartSwitch(),
                _alwaysOnSwitch(),
                _soundPicker(),
                _trendlineFramePicker(),
                if (kIsWeb) _appDownloads(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navModeTabs({required bool compact}) {
    return SegmentedButton<String>(
      segments: const [
        ButtonSegment(
          value: 'desks',
          label: Text('Desks'),
          icon: Icon(Icons.grid_view_outlined, size: 16),
        ),
        ButtonSegment(
          value: 'pairs',
          label: Text('Pairs'),
          icon: Icon(Icons.auto_graph, size: 16),
        ),
      ],
      selected: {_navMode},
      showSelectedIcon: false,
      onSelectionChanged: (values) {
        if (values.isEmpty) return;
        setState(() => _navMode = values.first);
      },
      style: ButtonStyle(
        visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
      ),
    );
  }

  Widget _pairRadar({required bool compact}) {
    final query = _pairQuery.trim().toUpperCase();
    final byPair = <String, List<Map<String, dynamic>>>{};
    for (final row in _pairRows) {
      final id = row['instrument_id']?.toString();
      if (id == null || id.isEmpty) continue;
      if (query.isNotEmpty && !id.contains(query)) continue;
      final key = id.toUpperCase();
      byPair.putIfAbsent(key, () => []).add(row);
    }
    final pairs = byPair.keys.toList()
      ..sort((a, b) {
        int rank(String id) {
          const pins = ['XAUUSD', 'XAGUSD', 'BTCUSD', 'ETHUSD', 'EURUSD', 'GBPUSD', 'USDJPY', 'USOIL', 'US500'];
          final index = pins.indexOf(id);
          return index < 0 ? 100 : index;
        }
        return rank(a).compareTo(rank(b)) == 0
            ? a.compareTo(b)
            : rank(a).compareTo(rank(b));
      });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'All pair signals',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: compact ? 13 : 15,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Ready, watch, and held signals. Selecting one draws it in the center chart.',
          style: TextStyle(
            color: const Color(0xFF8B98A5),
            fontSize: compact ? 10 : 11,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => _pairQuery = value),
          style: const TextStyle(fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search pair',
            prefixIcon: const Icon(Icons.search, size: 16),
            filled: true,
            fillColor: const Color(0xFF0A1A2A),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_pairRows.isEmpty)
          const Text(
            'Scanning public pairs…',
            style: TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
          )
        else if (pairs.isEmpty)
          const Text(
            'No pair matches that search.',
            style: TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
          )
        else
          ...pairs.take(compact ? 30 : 80).map((pair) {
            final signals = byPair[pair]!.toList();
            final readyCount = signals.where((row) =>
                row['order_valid'] == true &&
                (row['action'] == 'BUY' || row['action'] == 'SELL')).length;
            final unique = <String, Map<String, dynamic>>{};
            for (final row in signals) {
              final key =
                  '${row['style']}:${row['action']}:${row['setup_time'] ?? row['candle_time'] ?? row['entry']}';
              unique[key] = row;
            }
            final list = unique.values.toList()
              ..sort((a, b) {
                int rank(Map<String, dynamic> row) {
                  if (row['order_valid'] == true) return 0;
                  if (row['action'] == 'WAITING_FOR_CONFIRMATION') return 1;
                  return 2;
                }
                return rank(a).compareTo(rank(b));
              });
            return Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 6),
                title: Text(
                  pair,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
                subtitle: Text(
                  readyCount > 0
                      ? '$readyCount Ready · ${list.length} signal${list.length == 1 ? '' : 's'}'
                      : '${list.length} signal${list.length == 1 ? '' : 's'}',
                  style: TextStyle(
                    color: readyCount > 0
                        ? const Color(0xFF3DD68C)
                        : const Color(0xFF8B98A5),
                    fontSize: 10,
                  ),
                ),
                children: [
                  for (final row in list)
                    InkWell(
                      onTap: () {
                        setState(() {
                          _pairSignal = Map<String, dynamic>.from(row);
                          _style = 'home';
                        });
                      },
                      borderRadius: BorderRadius.circular(7),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A1A2A),
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: row['order_valid'] == true
                                ? const Color(0xFF3DD68C)
                                : const Color(0xFF34495E),
                          ),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row['style_label']?.toString() ??
                                        row['style']?.toString() ??
                                        'Signal',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 11,
                                    ),
                                  ),
                                  Text(
                                    row['gate'] != null
                                        ? 'WAITING · ${row['gate']}'
                                        : row['order_valid'] == true
                                            ? 'READY · ${row['action']}'
                                            : 'WATCH · ${row['action']}',
                                    style: TextStyle(
                                      color: row['order_valid'] == true
                                          ? const Color(0xFF3DD68C)
                                          : const Color(0xFFE6B84D),
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.show_chart, size: 16),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _alwaysOnSwitch({bool compact = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(compact ? 'Always on' : 'Always-on watch'),
          subtitle: compact
              ? null
              : const Text('Keep LiquidityPro open, stop laptop sleep, get desktop sirens'),
          value: _alwaysOn,
          onChanged: (value) => _applyAlwaysOn(value),
        ),
        if (!compact) ...[
          Text(
            _watchNote.isEmpty
                ? 'Browsers cannot alert every few seconds if LiquidityPro is fully quit. Leave the installed app open and prevent sleep.'
                : _watchNote,
            style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
          ),
          const SizedBox(height: 4),
          const Text(
            'Mac: System Settings → Battery → Options → Prevent automatic sleeping on power adapter. Also Allow alerts once.',
            style: TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _weekendSwitch({bool compact = false}) {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(compact ? 'Weekend' : 'Weekend session'),
      subtitle: compact ? null : const Text('Sat–Sun PKT: BTCUSD and ETHUSD only'),
      value: _weekendSession,
      onChanged: _setWeekendSession,
    );
  }

  Widget _chartSwitch({bool compact = false}) {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(compact ? 'Chart' : 'Show chart'),
      subtitle: compact ? null : const Text('Turn off for a wider, more compact ticket board'),
      value: _chartVisible,
      onChanged: _setChartVisible,
    );
  }

  Widget _appDownloads() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            onPressed: () async {
              final message = await installOnMac();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
            },
            icon: const Icon(Icons.install_desktop, size: 18),
            label: const Text('Install desktop app'),
          ),
          const SizedBox(height: 4),
          const Text(
            'Chrome: menu ⋮ → Cast, save, and share → Install page… after you are signed in. Safari Mac: File → Add to Dock.',
            style: TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _soundPicker() {
    final detail = _sounds.firstWhere((sound) => sound.$1 == _sound).$3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        const Text('Alert sound', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(detail, style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12)),
        Row(
          children: [
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                value: _sound,
                items: [
                  for (final sound in _sounds)
                    DropdownMenuItem(value: sound.$1, child: Text(sound.$2)),
                ],
                onChanged: (value) {
                  if (value != null) _setSound(value);
                },
              ),
            ),
            IconButton(
              tooltip: _sound == 'mute' ? 'Unmute' : 'Mute',
              onPressed: () => _setSound(_sound == 'mute' ? 'siren' : 'mute'),
              icon: Icon(_sound == 'mute' ? Icons.volume_off : Icons.volume_up_outlined),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _setTrendlineTf(String value) async {
    setState(() => _trendlineTf = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('trendline-tf', value);
    await _loadPairRadar();
  }

  Widget _trendlineFramePicker() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Trendline timeframe', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 2),
          const Text('Trendline signals use this chart. Other desks stay on their own timeframe.', style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12)),
          DropdownButton<String>(
            isExpanded: true,
            value: _trendlineTf,
            items: [
              for (final frame in _trendlineFrames)
                DropdownMenuItem(value: frame, child: Text(frame == 'D1' ? 'Daily' : frame == 'H1' ? '1 hour' : frame == 'H4' ? '4 hour' : frame == 'M5' ? '5 min' : frame == 'M30' ? '30 min' : '15 min')),
            ],
            onChanged: (value) {
              if (value != null) _setTrendlineTf(value);
            },
          ),
        ],
      ),
    );
  }

  Widget _deskSwitch(String id, String title, {bool compact = false}) {
    final label = compact
        ? switch (id) {
            'price' => 'Price',
            'swing' => 'Swing',
            'breakout' => 'Breakout',
            'trendline' => 'Trendline',
            'position' => 'Position',
            'stoplevel' => 'Stop entry',
            'smc' => 'SMC BOS',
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
        color: selected ? const Color(0xFF123A56) : const Color(0xFF0D2033),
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
