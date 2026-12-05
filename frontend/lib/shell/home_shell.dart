import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/install_app.dart';
import '../core/open_link.dart';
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
  static const _apkVersion = '1.0.2';
  String _style = 'liquidity';
  final Map<String, bool> _enabled = {
    'liquidity': true,
    'price': true,
    'swing': true,
    'position': true,
  };
  bool _weekendSession = true;
  bool _chartVisible = true;
  String _sound = 'chime';

  static const _sounds = [
    ('chime', 'Chime', 'Two clear notes'),
    ('bell', 'Bell', 'One long bell'),
    ('rise', 'Rise', 'Three notes going up'),
    ('knock', 'Knock', 'Two soft taps'),
    ('calm', 'Calm', 'A quiet pair of tones'),
  ];

  static const _desks = [
    ('liquidity', 'Liquidity', 'Sweep and reclaim'),
    ('price', 'Price action', 'Engulfing after a push'),
    ('swing', 'Swing trades', 'Pullback to the trend swing'),
    ('position', 'Position trades', '3–6 month EMA20 hold'),
  ];

  @override
  void initState() {
    super.initState();
    _loadEnabled();
  }

  Future<void> _loadEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final savedSound = prefs.getString('alert-sound');
    if (savedSound != null && _sounds.any((sound) => sound.$1 == savedSound)) {
      _sound = savedSound;
    }
    _weekendSession = prefs.getBool('weekend-session') ?? true;
    _chartVisible = prefs.getBool('chart-visible') ?? true;
    final raw = prefs.getString('desk-enabled');
    if (!mounted) return;
    if (raw == null || raw.isEmpty) {
      setState(() {});
      return;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      for (final desk in _desks) {
        final value = decoded[desk.$1];
        if (value is bool) _enabled[desk.$1] = value;
      }
    });
  }

  Future<void> _setEnabled(String id, bool value) async {
    setState(() {
      _enabled[id] = value;
      if (!value && _style == id) {
        for (final desk in _desks) {
          if (_enabled[desk.$1] == true) {
            _style = desk.$1;
            break;
          }
        }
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
    playReadySound(id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('alert-sound', id);
  }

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
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: HomePage(
              api: api,
              style: _style,
              enabled: _enabledStyles,
              weekendSession: _weekendSession,
              chartVisible: _chartVisible,
              alertSound: _sound,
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
              for (final desk in _desks)
                SizedBox(width: (MediaQuery.sizeOf(context).width - 36) / 2, child: _deskSwitch(desk.$1, desk.$2, compact: true)),
            ],
          ),
          _weekendSwitch(compact: true),
          _chartSwitch(compact: true),
          _soundPicker(),
          if (kIsWeb) _appDownloads(),
        ],
      ),
      );
    }
    return Container(
      width: 220,
      color: const Color(0xFF081827),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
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
          _weekendSwitch(),
          _chartSwitch(),
          _soundPicker(),
          if (kIsWeb) _appDownloads(),
        ],
      ),
    );
  }

  Widget _weekendSwitch({bool compact = false}) {
    return SwitchListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(compact ? 'Weekend' : 'Weekend session'),
      subtitle: compact ? null : const Text('Sat–Sun PKT: XAUUSD247, BTCUSD, ETHUSD only'),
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
            onPressed: () => openLink('${Uri.base.origin}/liquidity-pro.apk?v=$_apkVersion'),
            icon: const Icon(Icons.android, size: 18),
            label: const Text('Android APK · v$_apkVersion'),
          ),
          const Text(
            'The installed app always opens the latest published dashboard.',
            style: TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () async {
              final message = await installOnMac();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
            },
            icon: const Icon(Icons.laptop_mac, size: 18),
            label: const Text('Install on Mac'),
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
              tooltip: 'Play this sound',
              onPressed: () => playReadySound(_sound),
              icon: const Icon(Icons.volume_up_outlined),
            ),
          ],
        ),
      ],
    );
  }

  Widget _deskSwitch(String id, String title, {bool compact = false}) {
    final label = compact
        ? switch (id) {
            'price' => 'Price',
            'swing' => 'Swing',
            'position' => 'Position',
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
