import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../charts/chart_host.dart';
import '../core/api_client.dart';
import '../core/page_location.dart';
import '../core/open_link.dart';
import '../core/widgets.dart';
import '../notifications/browser_notice.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.api,
    this.style = 'home',
    this.onStyle,
    this.enabled = const {
      'liquidity',
      'price',
      'swing',
      'breakout',
      'trendline',
      'position',
      'stoplevel',
      'smc',
    },
    this.weekendSession = true,
    this.chartVisible = true,
    this.alertSound = 'siren',
    this.trendlineTf = 'M15',
    this.pairSignal,
  });

  final LiquidityApi api;
  final String style;
  final ValueChanged<String>? onStyle;
  final Set<String> enabled;
  final bool weekendSession;
  final bool chartVisible;
  final String alertSound;
  final String trendlineTf;
  final Map<String, dynamic>? pairSignal;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const Duration _readyWindow = Duration(minutes: 75);
  static const Duration _positionReadyWindow = Duration(days: 3);

  bool get _isHome => widget.style == 'home' || widget.style == 'all';
  Map<String, dynamic>? _board;
  List<Map<String, dynamic>> _orders = const [];
  String? _openSymbol;
  Map<String, dynamic>? _comparison;
  Map<String, dynamic>? _chart;
  Map<String, dynamic>? _backtest;
  String? _selected;
  Map<String, dynamic>? _pinnedSignal;
  String? _error;
  String? _backtestError;
  String _alertPermission = 'default';
  Map<String, dynamic>? _alertStatus;
  bool _loading = true;
  bool _testing = false;
  bool _trail = true;
  bool _srShadow = false;
  bool _heardReady = false;
  bool _behindSeeded = false;
  final Set<String> _heardBehind = {};
  final Set<String> _heard = {};
  final Set<String> _heardEarlyEntries = {};
  final Map<String, _PendingAlert> _pendingAlerts = {};
  final Set<String> _workerHeld = {};
  final List<String> _latencyLog = [];
  int _soundCue = 0;
  String _audioState = 'unknown';
  bool _earlySeeded = false;

  /// Tickets the user already clicked — siren stays off while they stay on the board.
  final Set<String> _ackedSounds = {};
  final Map<String, DateTime> _lastNag = {};
  static const Duration _nagEvery = Duration(seconds: 12);
  Map<String, String> _todoStatus = {};
  DateTime? _clearedAt;
  final Set<String> _clearedIds = {};
  /// Behind-ready cards stay until the user removes that card, or the same ticket moves to Ready.
  final Map<String, Map<String, dynamic>> _keptBehind = {};
  final Set<String> _dismissedBehind = {};
  List<Map<String, dynamic>> _history = const [];
  Timer? _refresh;
  Timer? _alertPing;
  Timer? _clock;
  int _loadGen = 0;
  String _pairQuery = '';
  String _historyQuery = '';
  String? _lastChartKey;
  bool _boardInFlight = false;
  DateTime? _lastHomeScan;
  Timer? _dismissSync;
  Timer? _candleLoad;

  @override
  void initState() {
    super.initState();
    _alertPermission = alertPermission();
    configureReadyAlerts(
      widget.enabled,
      widget.weekendSession,
      widget.alertSound,
      widget.trendlineTf,
    );
    listenAlertDismissals(_onWorkerDismiss);
    listenWorkerSignals(_onWorkerSignals);
    pingAlertWorker();
    _loadTodo().then((_) {
      if (mounted) _load(force: true);
    });
    // Home asks again every 8s once a full board is in, or every 5s while a partial scan is still filling in.
    // The service worker reuses that board instead of starting a second universe scan.
    _refresh = Timer.periodic(const Duration(seconds: 5), (_) => _load());
    _armCandleLoad();
    _alertPing = Timer.periodic(
      const Duration(seconds: 10),
      (_) => pingAlertWorker(),
    );
    // Tick every second so Valid/Expired labels update and expired cards drop immediately.
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final dropped = _retireExpiredTickets(_orders);
      final audio = browserAudioState();
      if (dropped ||
          audio != _audioState ||
          _readyRows().isNotEmpty ||
          _trailingRows().isNotEmpty) {
        setState(() => _audioState = audio);
      }
    });
  }

  @override
  void didUpdateWidget(HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.weekendSession != widget.weekendSession ||
        oldWidget.alertSound != widget.alertSound ||
        oldWidget.trendlineTf != widget.trendlineTf) {
      configureReadyAlerts(
        widget.enabled,
        widget.weekendSession,
        widget.alertSound,
        widget.trendlineTf,
      );
    }
    if (oldWidget.trendlineTf != widget.trendlineTf) {
      _load(force: true);
    }
    if (oldWidget.weekendSession != widget.weekendSession) {
      _selected = null;
      _chart = null;
      _load(force: true);
      return;
    }
    if (oldWidget.chartVisible != widget.chartVisible) {
      if (!widget.chartVisible) {
        _chart = null;
      } else {
        _load(force: true);
      }
    }
    if (oldWidget.pairSignal != widget.pairSignal &&
        widget.pairSignal != null) {
      final pair = Map<String, dynamic>.from(widget.pairSignal!);
      final id = pair['instrument_id']?.toString();
      if (id != null) {
        setState(() {
          _selected = id;
          _openSymbol = id;
          _pinnedSignal = pair;
          _chart = null;
        });
        _load(force: true);
      }
    }
    if (oldWidget.style == widget.style) return;
    _board = null;
    _chart = null;
    _backtest = null;
    _backtestError = null;
    _lastHomeScan = null;
    if (_openSymbol != null) _selected = _openSymbol;
    _loading = true;
    _load(force: true);
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _alertPing?.cancel();
    _clock?.cancel();
    _dismissSync?.cancel();
    _candleLoad?.cancel();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    if (_boardInFlight && !force) return;
    final now = DateTime.now().toUtc();
    if (!force &&
        _isHome &&
        _board != null &&
        _lastHomeScan != null &&
        now.difference(_lastHomeScan!) < _homeScanGap()) {
      return;
    }
    final gen = ++_loadGen;
    _boardInFlight = true;
    try {
      final trail = _trail ? '1' : '0';
      final shadow = _srShadow ? '1' : '0';
      late final Map<String, dynamic> board;
      late final List<Map<String, dynamic>> tradeRows;
      Map<String, dynamic> comparison = _comparison ?? const {};
      final fullUniverse = _isHome;
      if (_isHome) {
        // One shared scan avoids competing Yahoo fan-outs and heavy-route throttling.
        // The server returns its metals phase first, then later polls fill in the rest.
        final all = await widget.api.getJson(
          '/api/observer?style=all&trail=$trail&shadow=$shadow&tl_tf=${widget.trendlineTf}${_bookParam()}',
          timeout: const Duration(seconds: 45),
        );
        final comparisonRows = _rows(all);
        comparison = {
          ...all,
          'rows': comparisonRows,
          'trades': comparisonRows,
          'quotes': all['quotes'] ?? all['rows'],
        };
        if (!mounted || gen != _loadGen) return;
        _lastHomeScan = DateTime.now().toUtc();
        tradeRows = _rows(comparison);
        board = {
          ...comparison,
          'style': 'home',
          'style_label': 'Home',
          'title': 'Home',
          'instruction':
              'Home lists every ready trade from the desks you leave on, across Exness-listed symbols only. Highest desk trust first, then win rate. You place every order. Nothing is sent.',
          'rows': tradeRows,
          'quotes': comparison['quotes'] ?? comparison['rows'],
        };
      } else {
        // Desk board is the critical path — never kick a full-universe scan from a desk poll.
        board = await widget.api.getJson(
          '/api/observer?trail=$trail&style=${widget.style}&shadow=$shadow&tl_tf=${widget.trendlineTf}${_bookParam()}',
        );
        if (!mounted || gen != _loadGen) return;
        tradeRows = _rows(board);
        comparison = {
          'rows': tradeRows,
          'trades': tradeRows,
          'gated_count': board['gated_count'],
          'symbols_total': board['symbols_total'],
          'symbols_live': board['symbols_live'],
          'symbols_unavailable': board['symbols_unavailable'],
        };
        if (!mounted || gen != _loadGen) return;
      }
      final rows = _rows(board);
      final sessionRows = rows.where(_sessionAllows).toList();
      final receivedAt = DateTime.now().toUtc();
      for (final row in tradeRows) {
        row['client_received_at'] = receivedAt.toIso8601String();
        row.putIfAbsent('server_sent_at', () => board['server_sent_at']);
      }
      _pruneClearedIds();
      _retireExpiredTickets(tradeRows);
      _syncKeptBehind(tradeRows);
      _dropExpired(tradeRows, fullUniverse: fullUniverse);
      // Queue sounds only. They play from the card's first frame, after setState.
      _noticeReady(tradeRows);
      _noticeEarlyEntries(tradeRows);
      _noticeBehind(tradeRows);
      _drainWorkerHeld(tradeRows);
      final readyRows = _readyRowsFrom(tradeRows);
      final chartTrade = _pinnedMatch(tradeRows) ?? _chartTradeFor(readyRows);
      final selectedIsInSession = sessionRows.any(
        (row) => row['instrument_id']?.toString() == _selected,
      );
      final follow = _eligibleRow(board['follow']);
      final drawn = _eligibleRow(board['drawn']);
      final preferred =
          chartTrade?['instrument_id']?.toString() ??
          (selectedIsInSession ? _selected : null) ??
          follow?['instrument_id']?.toString() ??
          drawn?['instrument_id']?.toString() ??
          (sessionRows.isEmpty
              ? null
              : sessionRows.first['instrument_id']?.toString());
      if (!mounted || gen != _loadGen) return;
      final stateAt = DateTime.now().toUtc();
      for (final row in tradeRows) {
        row['client_state_at'] = stateAt.toIso8601String();
      }
      setState(() {
        _board = board;
        _orders = tradeRows;
        _comparison = comparison;
        _selected = preferred;
        _error = null;
        _loading = false;
        _alertPermission = alertPermission();
        _audioState = browserAudioState();
        _soundCue++;
      });
      _publishBoard(board, tradeRows);
      unawaited(_archiveSignals(tradeRows, readyRows));
      unawaited(_refreshChart(gen, chartTrade, preferred, trail));
      unawaited(_refreshAlertStatus());
    } on ApiException catch (error) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        // Keep the last good board / cached scoreboard visible when a refresh fails.
        if (_board != null) {
          _error = null;
          _loading = false;
        } else if (_comparison != null &&
            (_comparison!['quotes'] is List || _comparison!['rows'] is List)) {
          _board = {
            ..._comparison!,
            'style': 'home',
            'style_label': 'Home',
            'title': 'Home',
            'rows': _rows(_comparison),
            'quotes': _comparison!['quotes'] ?? _comparison!['rows'],
          };
          _orders = _rows(_board);
          _error = null;
          _loading = false;
        } else {
          _error = error.message;
          _loading = false;
        }
      });
    } finally {
      if (gen == _loadGen) _boardInFlight = false;
    }
  }

  void _armCandleLoad() {
    _candleLoad?.cancel();
    const periodMs = 15 * 60 * 1000;
    final delayMs =
        periodMs -
        (DateTime.now().toUtc().millisecondsSinceEpoch % periodMs) +
        2000;
    _candleLoad = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      _lastHomeScan = null;
      _load(force: true);
      _armCandleLoad();
    });
  }

  Duration _homeScanGap() {
    final phase = _board?['scan_phase']?.toString();
    if (phase == 'priority' ||
        phase == 'pins' ||
        phase == 'metals' ||
        phase == 'metals_quotes') {
      return const Duration(seconds: 3);
    }
    if (phase == null || phase == 'complete' || phase == 'm15') {
      return const Duration(seconds: 8);
    }
    return const Duration(seconds: 3);
  }

  Map<String, dynamic>? _pinnedMatch(List<Map<String, dynamic>> rows) {
    final pinned = _pinnedSignal;
    if (pinned == null) return null;
    final id = pinned['instrument_id']?.toString();
    final style = pinned['style']?.toString();
    for (final row in rows) {
      if (row['instrument_id']?.toString() != id) continue;
      if (style != null && row['style']?.toString() != style) continue;
      if (row['entry'] == null || row['stop'] == null || row['tp1'] == null) continue;
      return row;
    }
    return pinned;
  }

  String? _chartSide(Map<String, dynamic> row) {
    final action = row['action']?.toString();
    if (action == 'BUY' || action == 'SELL') return action;
    final explicit = row['early_entry_side']?.toString();
    if (explicit == 'BUY' || explicit == 'SELL') return explicit;
    final entry = row['entry'];
    final stop = row['stop'];
    if (entry is num && stop is num && stop != entry) {
      return stop < entry ? 'BUY' : 'SELL';
    }
    return action;
  }

  Future<void> _openSignal(Map<String, dynamic> row) async {
    final id = row['instrument_id']?.toString();
    if (id == null || id.isEmpty) return;
    final pinned = Map<String, dynamic>.from(row);
    setState(() {
      _selected = id;
      _pinnedSignal = pinned;
      _backtest = null;
      _backtestError = null;
    });
    await _refreshChart(_loadGen, pinned, id, _trail ? '1' : '0', force: true);
  }

  Map<String, dynamic>? _chartTradeFor(List<Map<String, dynamic>> readyRows) {
    Map<String, dynamic>? chartTrade;
    for (final row in readyRows) {
      if (_openSymbol != null &&
          row['instrument_id']?.toString() == _openSymbol) {
        chartTrade = row;
        break;
      }
    }
    chartTrade ??= readyRows.isEmpty ? null : readyRows.first;
    if (!_isHome &&
        chartTrade != null &&
        chartTrade['style']?.toString() != widget.style) {
      chartTrade = null;
      for (final row in readyRows) {
        if (row['style']?.toString() == widget.style) {
          chartTrade = row;
          break;
        }
      }
    }
    return chartTrade;
  }

  Future<void> _refreshChart(
    int gen,
    Map<String, dynamic>? chartTrade,
    String? preferred,
    String trail, {
    bool force = false,
  }) async {
    if (!widget.chartVisible || preferred == null) return;
    final chartStyle = chartTrade?['style']?.toString() ?? widget.style;
    final chartKey =
        '$preferred|$chartStyle|${chartTrade?['setup_time'] ?? ''}|${chartTrade?['entry']}|${chartTrade?['stop']}|${chartTrade?['tp1']}';
    final shouldReloadChart =
        force || _chart == null || chartKey != _lastChartKey || gen % 3 == 1;
    if (!shouldReloadChart) return;
    final timeframe = chartStyle == 'position'
        ? 'D1'
        : chartStyle == 'trendline'
            ? widget.trendlineTf
            : 'M15';
    try {
      final chart = await widget.api.getJson(
        '/api/observer/$preferred?timeframe=$timeframe&trail=$trail&style=$chartStyle&tl_tf=${widget.trendlineTf}',
      );
      if (!mounted || gen != _loadGen) return;
      _lastChartKey = chartKey;
      if (chartTrade != null) {
        final rawDecision =
            (chart['decision'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
        final entry = chartTrade['entry'];
        final stop = chartTrade['original_stop'] ?? chartTrade['stop'];
        final tp1 = chartTrade['tp1'];
        final tp2 = chartTrade['tp2'];
        final tp3 = chartTrade['tp3'];
        chart['decision'] = {
          ...rawDecision,
          'action': _chartSide(chartTrade),
          'entry': entry,
          'stop': stop,
          'tp1': tp1,
          'tp2': tp2,
          'tp3': tp3,
          'order_valid': chartTrade['order_valid'] == true ||
              chartTrade['action'] == 'BUY' ||
              chartTrade['action'] == 'SELL',
          'levels': {
            'entry': entry,
            'stop': stop,
            'tp1': tp1,
            'tp2': tp2,
            'tp3': tp3,
          },
        };
        chart['ticket_style'] = chartTrade['style_label'];
      }
      setState(() => _chart = chart);
    } on ApiException {
      return;
    }
  }

  void _publishBoard(
    Map<String, dynamic> board,
    List<Map<String, dynamic>> tradeRows,
  ) {
    final slim = tradeRows
        .map(
          (row) => {
            'instrument_id': row['instrument_id'],
            'action': row['action'],
            'style': row['style'],
            'order_valid': row['order_valid'],
            'fresh': row['fresh'],
            'setup_time': row['setup_time'],
            'candle_time': row['candle_time'],
            'signal_label': row['signal_label'],
            'candle_label': row['candle_label'],
            'entry': row['entry'],
            'stop': row['stop'],
            'tp1': row['tp1'],
            'tp2': row['tp2'],
            'tp3': row['tp3'],
            'manage_stage': row['manage_stage'],
            'manage_stop': row['manage_stop'],
            'manage_aim': row['manage_aim'],
            'trust_short': row['trust_short'],
            'trust_label': row['trust_label'],
            'desk': row['style_label'],
          },
        )
        .toList();
    publishWatchBoard(
      jsonEncode({
        'rows': slim,
        'scan_phase': board['scan_phase'],
        'symbols_live': board['symbols_live'],
        'server_sent_at': board['server_sent_at'],
        'scoreboard_updated_at': board['scoreboard_updated_at'],
      }),
    );
  }

  Future<void> _choose(String id) async {
    setState(() {
      _selected = id;
      _backtest = null;
      _backtestError = null;
    });
    await _load(force: true);
  }

  Future<void> _backtestSelected() async {
    final id = _selected;
    if (id == null) return;
    setState(() {
      _testing = true;
      _backtestError = null;
    });
    try {
      var backtestStyle = widget.style;
      if (_isHome) {
        backtestStyle = 'liquidity';
        for (final row in _readyRows()) {
          if (row['instrument_id']?.toString() == id) {
            backtestStyle = row['style']?.toString() ?? 'liquidity';
            break;
          }
        }
      }
      final result = await widget.api.postJson('/api/backtests', {
        'instrument_id': id,
        'timeframe': backtestStyle == 'position'
            ? 'D1'
            : backtestStyle == 'trendline'
                ? widget.trendlineTf
                : 'M15',
        'tl_tf': widget.trendlineTf,
        'spread': 0,
        'slippage': 0,
        'trail': _trail,
        'style': backtestStyle,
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
    unawaited(_refreshAlertStatus());
  }

  Future<void> _refreshAlertStatus() async {
    if (!mounted) return;
    // Home already owns the full-universe scan. Read the watcher's result from the
    // service worker instead of starting a second, independent serverless scan.
    final worker = workerWatchStatus() ?? const <String, dynamic>{};
    final tickets = <Map<String, dynamic>>[];
    for (final raw in (worker['tickets'] as List? ?? const [])) {
      if (raw is Map) tickets.add(Map<String, dynamic>.from(raw));
    }
    final localReady = _readyRows();
    final merged = <String, Map<String, dynamic>>{
      for (final row in _orders) _tradeId(row): row,
      for (final row in tickets) _tradeId(row): row,
    };
    final live = (_board?['symbols_live'] as num?)?.toInt();
    final readyCount =
        localReady.length > ((worker['ready_count'] as num?)?.toInt() ?? 0)
        ? localReady.length
        : ((worker['ready_count'] as num?)?.toInt() ?? 0);
    if (tickets.isNotEmpty) {
      _noticeReady(merged.values.toList());
      _noticeEarlyEntries(merged.values.toList());
      _noticeBehind(merged.values.toList());
    }
    setState(() {
      if (tickets.isNotEmpty) {
        _orders = merged.values.toList();
        if (_board != null) _board = {..._board!, 'rows': _orders};
        _soundCue++;
      }
      _alertStatus = {
        ...worker,
        'ready_count': readyCount,
        if (live != null) 'live_quotes': live,
        'note': readyCount > 0
            ? 'Watch found $readyCount placeable ticket${readyCount == 1 ? '' : 's'} in the current Home scan.'
            : 'Home scan is responding. No current setup clears the accuracy and timing gates.',
      };
    });
  }

  String _alertWatchNote() {
    final worker = workerWatchStatus();
    final status = _alertStatus ?? worker;
    if (status == null) {
      return 'Watch status updates when Home refreshes. Tap Allow alerts if notifications are still blocked.';
    }
    final ready =
        (status['ready_count'] as num?)?.toInt() ??
        ((status['alerts'] as List?)?.length ?? 0);
    final live =
        (status['live_quotes'] as num?)?.toInt() ??
        (status['majors_warm'] as num?)?.toInt();
    final note = status['note']?.toString();
    final liveText = live == null ? '' : ' · $live live quotes';
    if (note != null && note.isNotEmpty) return '$note$liveText';
    return ready > 0
        ? 'Background watch sees $ready ready ticket${ready == 1 ? '' : 's'}$liveText.'
        : 'Background watch is running$liveText. No ready ticket clears the gates right now.';
  }

  String _tradeId(Map<String, dynamic> row) =>
      '${row['style'] ?? widget.style}:${row['instrument_id']}:${row['action'] ?? ''}:${row['setup_time'] ?? row['candle_time'] ?? row['entry']}';

  bool _soundAcked(String id, String nagKey, {required bool trail}) {
    // Trailing uses its own ack key so Placed does not mute a later SL revise alert.
    if (trail)
      return _ackedSounds.contains(nagKey) ||
          _ackedSounds.contains('$id:trail:${nagKey.split(':').last}');
    return _ackedSounds.contains(id) || _ackedSounds.contains(nagKey);
  }

  void _ackSignalSound(Map<String, dynamic> row) {
    final id = _tradeId(row);
    final stage = row['manage_stage']?.toString();
    final trail = _needsUpdate(row);
    final nagKey = trail ? '$id:$stage' : id;
    if (trail) {
      _ackedSounds.add(nagKey);
      if (stage != null && stage.isNotEmpty)
        _ackedSounds.add('$id:trail:$stage');
    } else {
      _ackedSounds.add(id);
      _ackedSounds.add(nagKey);
    }
    // Far-future stamp so Flutter poll does not re-arm this ticket.
    _lastNag[nagKey] = DateTime.now().toUtc().add(const Duration(days: 365));
    if (!trail)
      _lastNag[id] = DateTime.now().toUtc().add(const Duration(days: 365));
    _heard.add(id);
    stopReadySound();
    _syncDismissalsToWorker();
    pingAlertWorker();
  }

  void _noticeReady(List<Map<String, dynamic>> rows) {
    // The first board only seeds tickets already on screen. Later dues wait
    // for that card's frame before the siren or the desktop notice.
    final now = DateTime.now().toUtc();
    for (final row in rows) {
      if (!_showInList(row)) continue;
      final id = _tradeId(row);
      final trail = _needsUpdate(row);
      final nagKey = trail ? '$id:${row['manage_stage']}' : id;
      if (_soundAcked(id, nagKey, trail: trail)) continue;
      final last = _lastNag[nagKey];
      final due = last == null || now.difference(last) >= _nagEvery;
      if (!due) continue;
      _heard.add(id);
      if (!_heardReady) {
        _lastNag[nagKey] = now;
        continue;
      }
      _queueAlert(nagKey, _readyAlert(row, trail));
    }
    final live = <String>{
      for (final row in rows.where(_showInList))
        _needsUpdate(row)
            ? '${_tradeId(row)}:${row['manage_stage']}'
            : _tradeId(row),
    };
    _lastNag.removeWhere(
      (id, _) => !live.contains(id) && !_ackedSounds.contains(id),
    );
    _pendingAlerts.removeWhere(
      (id, _) =>
          !live.contains(id) &&
          !id.startsWith('early:') &&
          !id.startsWith('behind:'),
    );
    _ackedSounds.removeWhere((id) {
      final base = id.split(':trail:').first.split(':aim_').first;
      if (live.contains(id)) return false;
      if (live.contains(base)) return false;
      return !live.any((key) => key.startsWith('$base:') || key == base);
    });
    _heardReady = true;
  }

  void _noticeEarlyEntries(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      if (row['early_entry_available'] != true) continue;
      final side = row['early_entry_side']?.toString();
      if (side != 'BUY' && side != 'SELL') continue;
      final id = 'early:${_tradeId({...row, 'action': side})}';
      if (!_heardEarlyEntries.add(id)) continue;
      if (!_earlySeeded) continue;
      final symbol = row['instrument_id']?.toString() ?? '';
      _queueAlert(
        id,
        _PendingAlert(
          sound: 'beep',
          title: 'EARLY $side · $symbol',
          body:
              'Unconfirmed. Entry ${row['entry']}  SL ${row['stop']}  TP1 ${row['tp1']}',
          tag: id,
          row: row,
        ),
      );
    }
    if (_heardEarlyEntries.length > 600) {
      _heardEarlyEntries.remove(_heardEarlyEntries.first);
    }
    _earlySeeded = true;
  }

  void _noticeBehind(List<Map<String, dynamic>> rows) {
    final live = <String>{};
    for (final row in rows) {
      if (!_isHeldRow(row) || row['early_entry_available'] == true) continue;
      final id = 'behind:${_tradeId(row)}';
      live.add(id);
      if (!_heardBehind.add(id)) continue;
      if (!_behindSeeded) continue;
      final entry = row['entry'];
      final stop = row['stop'];
      final explicit = row['early_entry_side']?.toString();
      final side = explicit == 'BUY' || explicit == 'SELL'
          ? explicit
          : entry is num && stop is num && stop < entry
          ? 'BUY'
          : 'SELL';
      final symbol = row['instrument_id']?.toString() ?? '';
      final gate = row['gate']?.toString();
      final why = gate == null || gate.isEmpty
          ? 'Waiting for confirmation'
          : 'Held by $gate';
      _queueAlert(
        id,
        _PendingAlert(
          sound: 'short',
          title: 'BEHIND READY · $side · $symbol',
          body:
              '$why. Entry ${row['entry']}  SL ${row['stop']}  TP1 ${row['tp1']}',
          tag: id,
          row: row,
        ),
      );
    }
    _pendingAlerts.removeWhere(
      (id, _) => id.startsWith('behind:') && !live.contains(id),
    );
    if (_heardBehind.length > 800) {
      _heardBehind.remove(_heardBehind.first);
    }
    _behindSeeded = true;
  }

  _PendingAlert _readyAlert(Map<String, dynamic> row, bool trail) {
    final action = row['action']?.toString() ?? 'Plan';
    final symbol = row['instrument_id']?.toString() ?? '';
    final side = action == 'BUY'
        ? 'BUY SIGNAL'
        : action == 'SELL'
        ? 'SELL SIGNAL'
        : actionLabel(action);
    final stage = row['manage_stage']?.toString();
    final trailTitle = stage == 'aim_tp3'
        ? 'UPDATE SL → TP1'
        : 'UPDATE SL → break even';
    final id = _tradeId(row);
    return _PendingAlert(
      sound: widget.alertSound,
      title: trail ? '$trailTitle · $side · $symbol' : '$side · $symbol',
      body: trail
          ? '$side. $trailTitle. New SL ${row['manage_stop'] ?? row['stop']}  Next TP ${row['manage_aim'] ?? row['tp2']}'
          : '$side. Entry ${row['entry']}  SL ${row['stop']}  TP1 ${row['tp1']}  TP2 ${row['tp2']}  TP3 ${row['tp3']}',
      tag: trail ? '$id:trail:$stage' : id,
      row: row,
    );
  }

  void _queueAlert(String key, _PendingAlert alert) {
    if (_pendingAlerts.containsKey(key)) return;
    _pendingAlerts[key] = alert;
  }

  void _onWorkerSignals(List<String> ids, String sound) {
    if (!_heardReady || ids.isEmpty) return;
    var queued = false;
    for (final id in ids) {
      if (_ackedSounds.contains(id)) continue;
      final row = _rowForAlertId(id);
      if (row == null) {
        _workerHeld.add(id);
        continue;
      }
      final last = _lastNag[id];
      final due = last == null || DateTime.now().toUtc().difference(last) >= _nagEvery;
      if (!due || _pendingAlerts.containsKey(id)) continue;
      final trail = id.contains(':trail:') || _needsUpdate(row);
      final alert = _readyAlert(row, trail);
      _pendingAlerts[id] = _PendingAlert(
        sound: sound == 'beep' ? 'beep' : widget.alertSound,
        title: alert.title,
        body: alert.body,
        tag: alert.tag,
        row: row,
      );
      queued = true;
    }
    if (queued && mounted) setState(() => _soundCue++);
  }

  void _drainWorkerHeld(List<Map<String, dynamic>> rows) {
    if (_workerHeld.isEmpty) return;
    final found = <String>[];
    for (final id in _workerHeld) {
      final row = _rowForAlertId(id, rows);
      if (row == null) continue;
      found.add(id);
      if (_ackedSounds.contains(id) || _pendingAlerts.containsKey(id)) continue;
      final last = _lastNag[id];
      if (last != null && DateTime.now().toUtc().difference(last) < _nagEvery) continue;
      final trail = id.contains(':trail:') || _needsUpdate(row);
      _pendingAlerts[id] = _readyAlert(row, trail);
    }
    _workerHeld.removeAll(found);
  }

  Map<String, dynamic>? _rowForAlertId(String id, [List<Map<String, dynamic>>? rows]) {
    for (final row in rows ?? _orders) {
      final tradeId = _tradeId(row);
      if (tradeId == id) return row;
      final stage = row['manage_stage']?.toString() ?? '';
      if ('$tradeId:$stage' == id || '$tradeId:trail:$stage' == id) return row;
    }
    return null;
  }

  void _onSignalFrame(String key) {
    final row = _rowForAlertId(key) ?? _pendingAlerts[key]?.row;
    if (row != null && row['client_painted_at'] == null) {
      row['client_painted_at'] = DateTime.now().toUtc().toIso8601String();
      if (mounted) setState(() {});
    }
    final pending = _pendingAlerts.remove(key);
    if (pending == null) return;
    if (key.startsWith('early:')) {
      final side = pending.row['early_entry_side']?.toString();
      final stillThere = _orders.any(
        (candidate) =>
            candidate['early_entry_available'] == true &&
            'early:${_tradeId({...candidate, 'action': side})}' == key,
      );
      if (!stillThere) return;
    } else if (key.startsWith('behind:')) {
      final stillThere = _orders.any(
        (candidate) =>
            'behind:${_tradeId(candidate)}' == key &&
            _isHeldRow(candidate) &&
            candidate['early_entry_available'] != true,
      );
      if (!stillThere) return;
    } else if (!_showInList(pending.row) && !_needsUpdate(pending.row)) {
      return;
    }
    final now = DateTime.now().toUtc();
    _lastNag[key] = now;
    final painted = DateTime.tryParse(row?['client_painted_at']?.toString() ?? '');
    final received = DateTime.tryParse(pending.row['client_received_at']?.toString() ?? '');
    final available = DateTime.tryParse(
      pending.row['signal_available_at']?.toString() ?? '',
    ) ?? _appearedAt(pending.row);
    final afterPaint = painted == null ? 0 : now.difference(painted).inMilliseconds;
    final afterResponse = received == null ? null : now.difference(received);
    final afterConfirm = available == null ? null : received?.difference(available);
    final symbol = pending.row['instrument_id']?.toString() ?? key;
    final side = pending.row['action']?.toString() ?? pending.row['early_entry_side']?.toString() ?? '';
    _latencyLog.insert(
      0,
      '$symbol $side · confirm→board ${_shortDelay(afterConfirm)} · response→sound ${_shortDelay(afterResponse)} · sound ${afterPaint}ms after card',
    );
    if (_latencyLog.length > 6) _latencyLog.removeLast();
    playReadySound(pending.sound, key);
    showSignalNotice(pending.title, pending.body, pending.tag);
    _syncDismissalsToWorker();
  }

  String _shortDelay(Duration? delay) {
    if (delay == null) return '—';
    if (delay.isNegative) return '0s';
    if (delay.inMinutes >= 1) return '${delay.inMinutes}m ${delay.inSeconds.remainder(60)}s';
    if (delay.inSeconds >= 1) return '${delay.inSeconds}.${(delay.inMilliseconds.remainder(1000) ~/ 100)}s';
    return '${delay.inMilliseconds}ms';
  }

  String _deliveryLine(Map<String, dynamic> row) {
    final confirmed = DateTime.tryParse(row['signal_available_at']?.toString() ?? '') ?? _appearedAt(row);
    final received = DateTime.tryParse(row['client_received_at']?.toString() ?? '');
    final painted = DateTime.tryParse(row['client_painted_at']?.toString() ?? '');
    final quote = row['age_seconds'];
    final parts = <String>[];
    if (confirmed != null) parts.add('Confirmed ${_pktLabel(confirmed)}');
    if (quote is num) parts.add('quote ${quote.round()}s old');
    if (confirmed != null && received != null) {
      parts.add('board ${_shortDelay(received.difference(confirmed))} after confirm');
    }
    if (received != null && painted != null) {
      parts.add('card ${_shortDelay(painted.difference(received))} after response');
    }
    return parts.join(' · ');
  }

  void _onWorkerDismiss(String id) {
    if (id.isEmpty) return;
    if (id.startsWith('behind:')) {
      unawaited(_dismissBehind(id.substring('behind:'.length)));
      return;
    }
    if (!mounted) {
      _clearedIds.add(id);
      _lastNag.remove(id);
      return;
    }
    setState(() {
      _clearedIds.add(id);
      _lastNag.remove(id);
    });
    _prefsHold?.setString(_storeKey('list-cleared-ids'), jsonEncode(_clearedIds.toList()));
    _syncDismissalsToWorker();
  }

  String _emptyReadyCopy() {
    if (widget.enabled.isEmpty)
      return 'Every desk is off. Turn one on in Settings.';
    if (_isWeekendPkt && !widget.weekendSession) {
      return 'Weekend session is off. No weekend trade will appear.';
    }
    if (_loading ||
        (_orders.isEmpty && (_board == null || _board!['rows'] == null))) {
      return 'Still loading quotes across the watched pairs…';
    }
    final meta = _board ?? _comparison ?? const <String, dynamic>{};
    final unavailable = (meta['symbols_unavailable'] as num?)?.toInt() ?? 0;
    final live = (meta['symbols_live'] as num?)?.toInt() ?? 0;
    final total = (meta['symbols_total'] as num?)?.toInt() ?? 0;
    final held = _heldRows().length;
    if (total > 0 && live == 0 && unavailable > 0) {
      return 'Quotes are still catching up ($unavailable of $total pairs unavailable). Ready tickets appear when a setup clears the accuracy gates.';
    }
    if (held > 0) {
      return 'No fresh trade is ready. $held setup${held == 1 ? '' : 's'} sat behind accuracy gates. Open Behind ready below to see which pairs are held and why.';
    }
    if (unavailable > 0) {
      return 'No fresh trade is ready. $unavailable pair${unavailable == 1 ? '' : 's'} still catching quotes; others have no setup that clears the gates.';
    }
    return 'No fresh trade is ready to place for the active desks and session.';
  }

  void _pruneClearedIds() {
    if (_clearedIds.isEmpty) return;
    final now = DateTime.now().toUtc();
    final keep = <String>{};
    for (final id in _clearedIds) {
      final setup = _setupFromTradeId(id);
      if (setup == null) {
        keep.add(id);
        continue;
      }
      final style = id.split(':').first;
      final close = style == 'position'
          ? const Duration(days: 1)
          : const Duration(minutes: 15);
      final ready = style == 'position' ? _positionReadyWindow : _readyWindow;
      // Keep dismissals through the ready window plus a short buffer.
      if (now.difference(setup.add(close)) <=
          ready + const Duration(hours: 6)) {
        keep.add(id);
      }
    }
    if (keep.length == _clearedIds.length) return;
    _clearedIds
      ..clear()
      ..addAll(keep);
    _prefsHold?.setString(_storeKey('list-cleared-ids'), jsonEncode(_clearedIds.toList()));
  }

  DateTime? _setupFromTradeId(String id) {
    final first = id.indexOf(':');
    if (first < 0) return null;
    final second = id.indexOf(':', first + 1);
    if (second < 0) return null;
    final third = id.indexOf(':', second + 1);
    if (third < 0) return null;
    return DateTime.tryParse(id.substring(third + 1));
  }

  void _silenceTrade(String id) {
    _ackedSounds.add(id);
    _lastNag[id] = DateTime.now().toUtc().add(const Duration(days: 365));
    _heard.add(id);
    stopReadySound();
    _syncDismissalsToWorker();
  }

  void _syncDismissalsToWorker() {
    _dismissSync?.cancel();
    _dismissSync = Timer(const Duration(milliseconds: 250), () {
      final trailingIds = <String>{
        for (final row in _orders.where(_needsUpdate)) _tradeId(row),
      };
      final dismissed = <String>{
        ..._clearedIds,
        ..._ackedSounds,
        for (final entry in _todoStatus.entries)
          if (entry.value != 'open' && !trailingIds.contains(entry.key))
            entry.key,
      };
      final placedSides = <String>{
        for (final entry in _todoStatus.entries)
          if (entry.value == 'placed' || entry.value == 'tp2')
            entry.key.split(':').skip(1).take(2).join(':'),
      }..removeWhere((side) => side.split(':').length != 2);
      // Trailing tickets that still need revise must keep SW alerts until clicked.
      dismissed.removeWhere(trailingIds.contains);
      for (final id in trailingIds) {
        if (_ackedSounds.contains(id)) dismissed.add(id);
        for (final key in _ackedSounds) {
          if (key.startsWith('$id:')) dismissed.add(key);
        }
      }
      syncAlertDismissals(dismissed);
      syncPlacedSides(placedSides);
    });
  }

  Future<void> _loadTodo() async {
    final prefs = await SharedPreferences.getInstance();
    _prefsHold = prefs;
    _srShadow = prefs.getBool('sr-shadow-mode') ?? false;
    if (!mounted) return;
    final raw = prefs.getString(_storeKey('trade-todo'));
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _todoStatus = decoded.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        );
      }
    }
    final cleared = prefs.getString(_storeKey('list-cleared-at'));
    if (cleared != null && cleared.isNotEmpty) {
      _clearedAt = DateTime.tryParse(cleared);
    }
    final clearedIds = prefs.getString(_storeKey('list-cleared-ids'));
    if (clearedIds != null && clearedIds.isNotEmpty) {
      final decoded = jsonDecode(clearedIds);
      if (decoded is List) {
        _clearedIds.addAll(decoded.map((item) => item.toString()));
      }
    }
    final behindRaw = prefs.getString(_storeKey('behind-ready-kept'));
    if (behindRaw != null && behindRaw.isNotEmpty) {
      final decoded = jsonDecode(behindRaw);
      if (decoded is List) {
        for (final item in decoded.whereType<Map>()) {
          final row = item.cast<String, dynamic>();
          if (!_isWatchedExnessSymbol(row)) continue;
          _keptBehind[_tradeId(row)] = row;
        }
      }
    }
    final behindDismissed = prefs.getString(_storeKey('behind-ready-dismissed'));
    if (behindDismissed != null && behindDismissed.isNotEmpty) {
      final decoded = jsonDecode(behindDismissed);
      if (decoded is List) {
        _dismissedBehind.addAll(decoded.map((item) => item.toString()));
        _keptBehind.removeWhere((id, _) => _dismissedBehind.contains(id));
      }
    }
    final historyRaw = prefs.getString(_storeKey('signal-history'));
    if (historyRaw != null && historyRaw.isNotEmpty) {
      final decoded = jsonDecode(historyRaw);
      if (decoded is List) {
        final cleaned = decoded
            .whereType<Map>()
            .map((row) => row.cast<String, dynamic>())
            .where(_isWatchedExnessSymbol)
            .toList();
        _history = cleaned;
        // Persist the purge so delisted pairs (e.g. XRPUSD) do not come back.
        if (cleaned.length != decoded.length) {
          await prefs.setString(_storeKey('signal-history'), jsonEncode(cleaned));
        }
      }
    }
    _syncDismissalsToWorker();
    setState(() {});
  }

  /// Symbols still on this observer's Exness allowlist. History and desks only keep these.
  bool _isWatchedExnessSymbol(Map<String, dynamic> row) {
    final id = row['instrument_id']?.toString();
    if (id == null || id.isEmpty) return false;
    // Keep only genuinely removed symbols filtered from old saved history. The Exness
    // FX catalog includes the official exotics below, so they must survive cleanup.
    const delisted = {
      'TRXUSD',
      'AVAXUSD',
      'COPPER',
      'DE40',
      'AU200',
      'EU50',
      'USDTRY',
      'EURTRY',
      'ADAUSD',
      'DOGEUSD',
      'DOTUSD',
      'LINKUSD',
      'BNBUSD',
      'XRPUSD',
      'LTCUSD',
      'BCHUSD',
      'SOLUSD',
    };
    if (delisted.contains(id)) return false;
    return !_wideSpread(id);
  }

  bool _wideSpread(String id) {
    const named = {
      'XPTUSD',
      'XPDUSD',
      'XCUUSD',
      'XALUSD',
      'XNIUSD',
      'XPBUSD',
      'XZNUSD',
      'XAUAUD',
      'XAUEUR',
      'XAUGBP',
      'XAGAUD',
      'XAGEUR',
      'XAGGBP',
      'XAUUSD247',
      'ETHBTC',
      'BTCJPY',
      'BTCUSDT',
    };
    if (named.contains(id)) return true;
    const currencies = {
      'DKK',
      'NOK',
      'SEK',
      'PLN',
      'MXN',
      'ZAR',
      'SGD',
      'HKD',
      'ILS',
      'CNH',
      'THB',
    };
    if (id.length == 6) {
      return currencies.contains(id.substring(0, 3)) || currencies.contains(id.substring(3));
    }
    return false;
  }

  Duration _trendlineClose() {
    switch (widget.trendlineTf) {
      case 'M5':
        return const Duration(minutes: 5);
      case 'M30':
        return const Duration(minutes: 30);
      case 'H1':
        return const Duration(hours: 1);
      case 'H4':
        return const Duration(hours: 4);
      case 'D1':
        return const Duration(days: 1);
      default:
        return const Duration(minutes: 15);
    }
  }

  Duration _readyWindowFor(Map<String, dynamic> row) {
    final style = row['style']?.toString() ?? '';
    if (style == 'position' || (style == 'trendline' && widget.trendlineTf == 'D1')) {
      return _positionReadyWindow;
    }
    if (style == 'trendline') {
      final scaled = _trendlineClose() * 5;
      return scaled > _readyWindow ? scaled : _readyWindow;
    }
    return _readyWindow;
  }

  Duration _candleCloseFor(Map<String, dynamic> row) {
    final style = row['style']?.toString() ?? '';
    if (style == 'position') return const Duration(days: 1);
    if (style == 'trendline') return _trendlineClose();
    return const Duration(minutes: 15);
  }

  bool _isManageUpdate(Map<String, dynamic> row) {
    final stage = row['manage_stage']?.toString();
    return stage == 'aim_be' || stage == 'aim_tp3';
  }

  DateTime? _appearedAt(Map<String, dynamic> row) {
    final raw = row['setup_time']?.toString();
    final setupAt = raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
    if (setupAt == null) return null;
    return setupAt.toUtc().add(_candleCloseFor(row));
  }

  Duration? _timeLeft(Map<String, dynamic> row) {
    final appearedAt = _appearedAt(row);
    if (appearedAt == null) return null;
    final ends = appearedAt.add(_readyWindowFor(row));
    final left = ends.difference(DateTime.now().toUtc());
    return left.isNegative ? Duration.zero : left;
  }

  bool _isTimeExpired(Map<String, dynamic> row) {
    // Trailing revise tickets are not bound to the ready countdown.
    if (_needsUpdate(row)) return false;
    final appearedAt = _appearedAt(row);
    if (appearedAt == null) return false;
    return !DateTime.now().toUtc().isBefore(
      appearedAt.add(_readyWindowFor(row)),
    );
  }

  String _timeLeftLabel(Map<String, dynamic> row) {
    if (_needsUpdate(row)) return 'Revise now';
    final left = _timeLeft(row);
    if (left == null) return 'Timing unknown';
    if (left == Duration.zero || _isTimeExpired(row)) return 'Expired';
    final mins = left.inMinutes;
    final secs = left.inSeconds.remainder(60);
    if (mins >= 60) return 'Valid ${mins ~/ 60}h ${mins.remainder(60)}m';
    if (mins > 0) return 'Valid ${mins}m ${secs.toString().padLeft(2, '0')}s';
    return 'Valid ${secs}s';
  }

  bool _orderStillValid(Map<String, dynamic> row) {
    final action = row['action']?.toString();
    if (action != 'BUY' && action != 'SELL') return false;
    if (row['entry'] == null || row['stop'] == null) return false;
    if (row['fresh'] == false) return false;
    if (_isTimeExpired(row)) return false;
    // Price may already be at break-even. That ticket still belongs in Ready until the window ends.
    if (_isManageUpdate(row)) return true;
    if (row['order_valid'] == false) return false;
    return true;
  }

  /// Pin time-expired ready tickets so the same setup cannot flicker back into Ready.
  bool _retireExpiredTickets(Iterable<Map<String, dynamic>> rows) {
    var changed = false;
    for (final row in rows) {
      if (_needsUpdate(row)) continue;
      final action = row['action']?.toString();
      if (action != 'BUY' && action != 'SELL') continue;
      if (!_isTimeExpired(row)) continue;
      if (row['early_entry_available'] == true) continue;
      if (_isBehindReadyRow(row)) continue;
      if (_keptBehind.containsKey(_tradeId(row))) continue;
      final id = _tradeId(row);
      if (_clearedIds.add(id)) changed = true;
      _lastNag.remove(id);
      _ackedSounds.add(id);
    }
    if (changed) {
      _prefsHold?.setString(
        _storeKey('list-cleared-ids'),
        jsonEncode(_clearedIds.toList()),
      );
      stopReadySound();
      _syncDismissalsToWorker();
    }
    return changed;
  }

  Future<void> _archiveSignals(
    List<Map<String, dynamic>> tradeRows,
    List<Map<String, dynamic>> readyRows,
  ) async {
    final readyIds = {for (final row in readyRows) _tradeId(row)};
    final byId = {
      for (final row in _history)
        if (_isWatchedExnessSymbol(row))
          _tradeId(row): Map<String, dynamic>.from(row),
    };
    for (final row in tradeRows) {
      if (!_isWatchedExnessSymbol(row)) continue;
      final action = row['action']?.toString();
      if (action != 'BUY' && action != 'SELL') continue;
      if (row['entry'] == null || row['stop'] == null) continue;
      if (!_deskEnabled(row)) continue;
      final id = _tradeId(row);
      final snapshot = {
        'id': id,
        'instrument_id': row['instrument_id'],
        'action': row['action'],
        'style': row['style'],
        'style_label': row['style_label'],
        'entry': row['entry'],
        'stop': row['original_stop'] ?? row['stop'],
        'tp1': row['tp1'],
        'tp2': row['tp2'],
        'tp3': row['tp3'],
        'setup_time': row['setup_time'],
        'signal_label': row['signal_label'],
        'win_rate': row['win_rate'],
        'trust_score': row['trust_score'],
        'trust_label': row['trust_label'],
        'trust_short': row['trust_short'],
        'trust_tone': row['trust_tone'],
        'trust_note': row['trust_note'],
        'plan': row['plan'],
        'saved_at': DateTime.now().toUtc().toIso8601String(),
      };
      byId[id] = snapshot;
    }
    for (final entry in byId.entries) {
      final live = readyIds.contains(entry.key);
      final todo = _todoStatus[entry.key] ?? 'open';
      final cleared = _clearedIds.contains(entry.key);
      entry.value['status'] = live
          ? 'ready'
          : cleared
          ? 'cleared'
          : todo == 'rejected'
          ? 'rejected'
          : todo != 'open'
          ? 'placed'
          : 'expired';
    }
    final sorted = byId.values.toList()
      ..sort((a, b) {
        final left =
            DateTime.tryParse(
              a['setup_time']?.toString() ?? a['saved_at']?.toString() ?? '',
            ) ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final right =
            DateTime.tryParse(
              b['setup_time']?.toString() ?? b['saved_at']?.toString() ?? '',
            ) ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return right.compareTo(left);
      });
    _history = sorted.take(400).toList();
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setString(_storeKey('signal-history'), jsonEncode(_history));
  }

  bool _deskEnabled(Map<String, dynamic> row) {
    final style = row['style']?.toString() ?? 'liquidity';
    return widget.enabled.contains(style);
  }

  bool get _isWeekendPkt {
    final weekday = DateTime.now()
        .toUtc()
        .add(const Duration(hours: 5))
        .weekday;
    return weekday == DateTime.saturday || weekday == DateTime.sunday;
  }

  bool _sessionAllows(Map<String, dynamic> row) {
    if (!_isWeekendPkt) return true;
    if (!widget.weekendSession) return false;
    const weekendSymbols = {'BTCUSD', 'ETHUSD'};
    return weekendSymbols.contains(row['instrument_id']?.toString());
  }

  bool _showInList(Map<String, dynamic> row) {
    if (!_deskEnabled(row)) return false;
    if (!_isHome) {
      final style = row['style']?.toString() ?? 'liquidity';
      if (style != widget.style) return false;
    }
    if (!_sessionAllows(row)) return false;
    final id = _tradeId(row);
    final status = _todoStatus[id] ?? 'open';
    if (status == 'rejected') return false;
    // Placed tickets reappear in the trailing panel when SL / TP must be revised.
    if (_needsUpdate(row)) {
      return row['entry'] != null && row['stop'] != null;
    }
    if (_sameSideAlreadyPlaced(row)) return false;
    if (status != 'open') return false;
    if (_clearedIds.contains(id)) return false;
    if (_isTimeExpired(row)) return false;
    return _orderStillValid(row);
  }

  Future<void> _clearFromNow() async {
    final now = DateTime.now().toUtc();
    // Only clear tickets currently shown as ready on this desk/home view.
    final ids = _orders.where(_showInList).map(_tradeId).toSet();
    setState(() {
      _clearedAt = now;
      _clearedIds.addAll(ids);
      for (final id in ids) {
        _lastNag.remove(id);
      }
    });
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setString(_storeKey('list-cleared-at'), now.toIso8601String());
    await prefs.setString(_storeKey('list-cleared-ids'), jsonEncode(_clearedIds.toList()));
    _syncDismissalsToWorker();
  }

  Future<void> _clearSignalHistory() async {
    setState(() => _history = const []);
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setString(_storeKey('signal-history'), '[]');
  }

  bool _isHeldRow(Map<String, dynamic> row) {
    if (!_deskEnabled(row)) return false;
    if (!_isHome) {
      final style = row['style']?.toString() ?? 'liquidity';
      if (style != widget.style) return false;
    }
    if (!_sessionAllows(row)) return false;
    if (_clearedIds.contains(_tradeId(row))) return false;
    if ((_todoStatus[_tradeId(row)] ?? 'open') != 'open') return false;
    if (_sameSideAlreadyPlaced(row)) return false;
    if (_orderStillValid(row)) return false;
    if (row['projected'] == true) return false;
    if (row['entry'] == null || row['stop'] == null) return false;
    if (row['gate'] != null) return true;
    return row['action']?.toString() == 'WAITING_FOR_CONFIRMATION';
  }

  bool _isBehindReadyRow(Map<String, dynamic> row) {
    if (row['early_entry_available'] == true) return false;
    if (!_isHeldRow(row)) return false;
    return _behindStillOpen(row);
  }

  /// A held ticket stays only while it can still become a placeable Ready trade.
  bool _behindStillOpen(Map<String, dynamic> row) {
    if (row['entry'] == null || row['stop'] == null) return false;
    if (_isTimeExpired(row)) return false;
    if (row['unconfirmed_label'] != null) return false;
    final gate = row['gate']?.toString();
    if (gate == 'late' || gate == 'expired') return false;
    final plan = row['plan']?.toString() ?? '';
    if (plan.contains('too late') ||
        plan.contains('already reached the stop') ||
        plan.contains('already reached TP1') ||
        plan.contains('no longer placeable')) {
      return false;
    }
    return true;
  }

  bool _showKeptBehind(Map<String, dynamic> row) {
    if (!_isWatchedExnessSymbol(row)) return false;
    if (!_deskEnabled(row)) return false;
    if (!_isHome) {
      final style = row['style']?.toString() ?? 'liquidity';
      if (style != widget.style) return false;
    }
    if (!_sessionAllows(row)) return false;
    final id = _tradeId(row);
    if (_dismissedBehind.contains(id)) return false;
    if ((_todoStatus[id] ?? 'open') != 'open') return false;
    if (row['entry'] == null || row['stop'] == null) return false;
    if (!_behindStillOpen(row)) return false;
    for (final live in _orders) {
      if (_tradeId(live) == id && _showInList(live)) return false;
    }
    return true;
  }

  void _syncKeptBehind(List<Map<String, dynamic>> rows) {
    final before = _keptBehind.keys.toSet();
    final liveById = <String, Map<String, dynamic>>{
      for (final row in rows) _tradeId(row): row,
    };
    final seenPairs = <String>{
      for (final row in rows)
        if (row['instrument_id'] != null) row['instrument_id'].toString(),
    };
    for (final row in rows) {
      final id = _tradeId(row);
      if (_showInList(row)) {
        _keptBehind.remove(id);
        continue;
      }
      if (_dismissedBehind.contains(id)) {
        _keptBehind.remove(id);
        continue;
      }
      if (!_isBehindReadyRow(row)) continue;
      final next = Map<String, dynamic>.from(row);
      final previous = _keptBehind[id];
      next['dashboard_seen_at'] = previous?['dashboard_seen_at'] ??
          DateTime.now().toUtc().toIso8601String();
      _keptBehind[id] = next;
    }
    _keptBehind.removeWhere((id, kept) {
      if (_dismissedBehind.contains(id)) return true;
      final live = liveById[id];
      if (live != null) return !_isBehindReadyRow(live) || _showInList(live);
      final pair = kept['instrument_id']?.toString();
      // Drop it once this pair is on the board and that setup is gone.
      // A partial scan that has not reached the pair yet leaves it in place.
      if (pair != null && seenPairs.contains(pair)) return true;
      return !_behindStillOpen(kept);
    });
    final after = _keptBehind.keys.toSet();
    if (before.length != after.length || !before.containsAll(after)) {
      unawaited(_persistBehind());
    }
  }

  Future<void> _persistBehind() async {
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setString(
      _storeKey('behind-ready-kept'),
      jsonEncode(_keptBehind.values.toList()),
    );
    await prefs.setString(
      _storeKey('behind-ready-dismissed'),
      jsonEncode(_dismissedBehind.toList()),
    );
  }

  Future<void> _dismissBehind(String id) async {
    if (!mounted) {
      _keptBehind.remove(id);
      _dismissedBehind.add(id);
      return;
    }
    setState(() {
      _keptBehind.remove(id);
      _dismissedBehind.add(id);
    });
    await _persistBehind();
  }

  List<Map<String, dynamic>> _heldRows() {
    final byId = <String, Map<String, dynamic>>{
      for (final entry in _keptBehind.entries)
        if (_showKeptBehind(entry.value)) entry.key: entry.value,
    };
    for (final row in _orders.where(_isBehindReadyRow)) {
      final id = _tradeId(row);
      if (_dismissedBehind.contains(id)) continue;
      byId[id] = row;
    }
    for (final row in _orders.where(_isHeldRow)) {
      if (row['early_entry_available'] == true) byId[_tradeId(row)] = row;
    }
    final held = _keepBestPerPair(byId.values.toList());
    held.sort((a, b) {
      DateTime? setupTime(Map<String, dynamic> row) {
        for (final key in const ['setup_time', 'signal_time', 'candle_time']) {
          final raw = row[key]?.toString();
          if (raw == null || raw.isEmpty) continue;
          final parsed = DateTime.tryParse(raw);
          if (parsed != null) return parsed.toUtc();
        }
        return null;
      }

      final leftTime = setupTime(a)?.millisecondsSinceEpoch;
      final rightTime = setupTime(b)?.millisecondsSinceEpoch;
      if (leftTime != rightTime) {
        if (leftTime == null) return 1;
        if (rightTime == null) return -1;
        return rightTime.compareTo(leftTime);
      }
      final leftTrust = a['trust_score'] is num
          ? (a['trust_score'] as num).toDouble()
          : -1;
      final rightTrust = b['trust_score'] is num
          ? (b['trust_score'] as num).toDouble()
          : -1;
      final trustOrder = rightTrust.compareTo(leftTrust);
      if (trustOrder != 0) return trustOrder;
      final leftRate = a['win_rate'] is num
          ? (a['win_rate'] as num).toDouble()
          : -1;
      final rightRate = b['win_rate'] is num
          ? (b['win_rate'] as num).toDouble()
          : -1;
      return rightRate.compareTo(leftRate);
    });
    return held;
  }

  String _storeKey(String name) {
    final book = _deskBook();
    if (book.isEmpty) return name;
    return '$name-$book';
  }

  String _bookParam() {
    final book = _deskBook();
    if (book.isEmpty) return '';
    return '&book=${Uri.encodeQueryComponent(book)}';
  }

  String _deskBook() {
    final page = pageLocation();
    final query = page.queryParameters['book'];
    if (query != null && query.trim().isNotEmpty) return query.trim();
    final match = RegExp(r'/(focus2|wide1|wide2|focus)(/|$)').firstMatch(page.path);
    return match?.group(1) ?? '';
  }

  double _reliability(Map<String, dynamic> row) {
    final trust = row['trust_score'] is num ? (row['trust_score'] as num).toDouble() : 0;
    final win = row['win_rate'] is num ? (row['win_rate'] as num).toDouble() : 0;
    final valid = row['order_valid'] == true ? 2 : 0;
    return valid + trust.toDouble() + win.toDouble();
  }

  List<Map<String, dynamic>> _keepBestPerPair(List<Map<String, dynamic>> rows) {
    final best = <String, Map<String, dynamic>>{};
    final counts = <String, int>{};
    for (final row in rows) {
      final key = '${row['instrument_id']}:${row['action']}';
      counts[key] = (counts[key] ?? 0) + 1;
      final current = best[key];
      if (current == null || _reliability(row) > _reliability(current)) {
        best[key] = row;
      }
    }
    return best.entries.map((entry) {
      final row = Map<String, dynamic>.from(entry.value);
      if ((counts[entry.key] ?? 0) > 1) row['reliability_label'] = 'More reliable';
      return row;
    }).toList();
  }

  String _dashboardSeenLabel(Map<String, dynamic> row) {
    final raw = row['dashboard_seen_at']?.toString();
    final parsed = raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
    if (parsed != null) return 'On the dashboard since ${_pktLabel(parsed.toLocal())}';
    return _appearedLabel(row);
  }

  Future<void> _clearBehindReady() async {
    setState(() {
      _dismissedBehind.addAll(_keptBehind.keys);
      _keptBehind.clear();
    });
    stopReadySound();
    await _persistBehind();
  }

  String _appearedLabel(Map<String, dynamic> row) {
    final raw = row['setup_time']?.toString();
    final parsed = raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
    if (parsed != null)
      return 'On the list since ${_pktLabel(parsed.add(_candleCloseFor(row)))}';
    final label = row['signal_label']?.toString();
    if (label != null && label.isNotEmpty) return 'On the list since $label';
    return 'On the list since —';
  }

  String _pktLabel(DateTime time) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final pkt = time.toUtc().add(const Duration(hours: 5));
    final hour24 = pkt.hour;
    final period = hour24 >= 12 ? 'PM' : 'AM';
    final hour = hour24 % 12 == 0 ? 12 : hour24 % 12;
    final minute = pkt.minute.toString().padLeft(2, '0');
    return '${pkt.day} ${months[pkt.month - 1]}, $hour:$minute $period PKT';
  }

  bool _sameSideAlreadyPlaced(Map<String, dynamic> row) {
    final pair = row['instrument_id']?.toString();
    final side = row['action']?.toString();
    if (pair == null || (side != 'BUY' && side != 'SELL')) return false;
    for (final entry in _todoStatus.entries) {
      if (entry.value != 'placed' && entry.value != 'tp2') continue;
      final parts = entry.key.split(':');
      if (parts.length < 3) continue;
      if (parts[1] == pair && parts[2] == side) return true;
    }
    return false;
  }

  bool _needsUpdate(Map<String, dynamic> row) {
    final status = _todoStatus[_tradeId(row)] ?? 'open';
    final stage = row['manage_stage']?.toString();
    if (status == 'open' || status == 'tp2') return false;
    if (stage == 'aim_be' && status == 'placed') return true;
    if (stage == 'aim_tp3' && status != 'tp2') return true;
    return false;
  }

  void _dropExpired(
    List<Map<String, dynamic>> rows, {
    required bool fullUniverse,
  }) {
    final byId = {for (final row in rows) _tradeId(row): row};
    final remove = <String>[];
    for (final entry in _todoStatus.entries) {
      final row = byId[entry.key];
      if (row != null && row['manage_stage'] == 'closed') {
        remove.add(entry.key);
        continue;
      }
      // Desk-only snapshots must not wipe open todos that belong to other desks.
      if (row == null && entry.value == 'open') {
        if (!fullUniverse) {
          final style = entry.key.split(':').first;
          if (style != widget.style) continue;
        }
        remove.add(entry.key);
      }
    }
    for (final id in remove) {
      _todoStatus.remove(id);
    }
    if (remove.isNotEmpty) {
      _prefsHold?.setString(_storeKey('trade-todo'), jsonEncode(_todoStatus));
    }
  }

  SharedPreferences? _prefsHold;

  Future<void> _setTodo(String id, String status) async {
    setState(() {
      _todoStatus[id] = status;
      _silenceTrade(id);
    });
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setString(_storeKey('trade-todo'), jsonEncode(_todoStatus));
    _syncDismissalsToWorker();
  }

  Future<void> _rejectTrade(String id) async {
    await _setTodo(id, 'rejected');
  }

  void _openTrade(Map<String, dynamic> row) {
    _ackSignalSound(row);
    final id = row['instrument_id']?.toString();
    final style = row['style']?.toString();
    _openSymbol = id;
    if (!_isHome &&
        style != null &&
        style != widget.style &&
        widget.onStyle != null) {
      widget.onStyle!(style);
      return;
    }
    if (id != null) _choose(id);
  }

  String _resultLabel(Object? level, Object? entry, String? action) {
    if (level is! num || entry is! num || entry == 0) return '';
    final value = action == 'SELL'
        ? (entry - level) / entry * 100
        : (level - entry) / entry * 100;
    final text = value.abs().toStringAsFixed(2);
    if (value > 0) return 'Win $text%';
    if (value < 0) return 'Loss $text%';
    return '0.00%';
  }

  Future<void> _copyTicket(Map<String, dynamic> row) async {
    final earlyEntry = row['early_entry'] == true;
    if (!earlyEntry) _ackSignalSound(row);
    final action = row['action']?.toString();
    final entry = row['entry'];
    String line(String name, Object? price) {
      final result = _resultLabel(price, entry, action);
      return result.isEmpty
          ? '$name ${_copyPrice(price)}'
          : '$name ${_copyPrice(price)}  $result';
    }

    final side = action == 'BUY'
        ? 'BUY SIGNAL'
        : action == 'SELL'
        ? 'SELL SIGNAL'
        : actionLabel(action);
    final lines = [
      if (earlyEntry)
        'EARLY STARTER — UNCONFIRMED; only scale if this setup later becomes Ready',
      '$side ${row['instrument_id']}',
      'Side $side',
      'Entry ${_copyPrice(entry)}',
      line('SL', row['stop']),
      line('TP1', row['tp1']),
      line('TP2', row['tp2']),
      line('TP3', row['tp3']),
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1200),
        content: Text(
          '${earlyEntry ? 'Early ' : ''}$side ${row['instrument_id']} levels copied',
        ),
      ),
    );
  }

  Future<void> _copyLevel(
    String name,
    Object? price, {
    Map<String, dynamic>? row,
  }) async {
    if (row != null && row['early_entry'] != true) _ackSignalSound(row);
    final text = _copyPrice(price);
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 900),
        content: Text('$name $text copied'),
      ),
    );
  }

  Future<void> _copyHeldLevels(Map<String, dynamic> row) async {
    final explicitSide = row['early_entry_side']?.toString();
    final entry = row['entry'];
    final stop = row['stop'];
    final side = explicitSide == 'BUY' || explicitSide == 'SELL'
        ? explicitSide
        : entry is num && stop is num && stop < entry
        ? 'BUY'
        : 'SELL';
    String line(String name, Object? price) {
      final result = _resultLabel(price, entry, side);
      return result.isEmpty
          ? '$name ${_copyPrice(price)}'
          : '$name ${_copyPrice(price)}  $result';
    }

    final detail = row['gate_detail']?.toString();
    final gate = row['gate']?.toString();
    final lines = [
      'BEHIND READY — HELD / NOT READY',
      '$side ${row['instrument_id']}',
      if (gate != null)
        'Reason: $gate${detail == null || detail.isEmpty ? '' : ' · $detail'}',
      line('Entry', entry),
      line('SL', stop),
      line('TP1', row['tp1']),
      line('TP2', row['tp2']),
      line('TP3', row['tp3']),
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1400),
        content: Text('${row['instrument_id']} held reference levels copied'),
      ),
    );
  }

  Future<void> _copySymbol(Object? symbol, {Map<String, dynamic>? row}) async {
    if (row != null) _ackSignalSound(row);
    final text = symbol?.toString().trim() ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 900),
        content: Text('$text copied'),
      ),
    );
  }

  String _copyPrice(Object? value) {
    if (value is! num) return '';
    final abs = value.abs();
    final digits = abs >= 100
        ? 2
        : abs >= 10
        ? 3
        : 5;
    return value.toStringAsFixed(digits);
  }

  List<Map<String, dynamic>> _rows(Map<String, dynamic>? board) {
    return ((board?['rows'] as List?) ?? const [])
        .whereType<Map>()
        .map((row) => row.cast<String, dynamic>())
        .toList();
  }

  List<Map<String, dynamic>> _mergeTradeRows(
    List<Map<String, dynamic>> primary,
    List<Map<String, dynamic>> extra,
  ) {
    final byId = <String, Map<String, dynamic>>{
      for (final row in extra) _tradeId(row): row,
    };
    for (final row in primary) {
      byId[_tradeId(row)] = row;
    }
    return byId.values.toList();
  }

  Map<String, dynamic>? _eligibleRow(Object? value) {
    if (value is! Map) return null;
    final row = value.cast<String, dynamic>();
    return _sessionAllows(row) ? row : null;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _board == null)
      return const Center(child: CircularProgressIndicator());
    if (_error != null && _board == null) {
      return Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Prices are not loading',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(_error!),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => _load(force: true),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    final quoteRows = _quoteRows().where(_sessionAllows).toList();
    final rows = _rows(_board).where(_sessionAllows).toList();
    Map<String, dynamic>? shown;
    for (final row in [...rows, ...quoteRows]) {
      if (row['instrument_id']?.toString() == _selected) {
        shown = row;
        break;
      }
    }
    shown ??=
        _eligibleRow(_board?['follow']) ??
        _eligibleRow(_board?['drawn']) ??
        (quoteRows.isEmpty ? null : quoteRows.first);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        final follow = shown == null
            ? const <Widget>[]
            : _follow(
                shown,
                (_board?['record'] as Map?)?.cast<String, dynamic>(),
              );
        final chart = widget.chartVisible
            ? _chartPanel()
            : const SizedBox.shrink();
        final tools = _tools(shown);
        final pairs = _pairGrid(quoteRows.isNotEmpty ? quoteRows : rows, wide);
        final ticketColumns = !wide
            ? 1
            : constraints.maxWidth >= 1400
            ? 2
            : 1;
        final tickets = _ticketBoard(ticketColumns);
        final trailing = _trailingPanel();
        final details = _details(shown, pairs, tools, follow);
        if (!wide) {
          return ListView(
            children: [
              tickets,
              const SizedBox(height: 10),
              trailing,
              if (widget.chartVisible) ...[const SizedBox(height: 10), chart],
              details,
            ],
          );
        }
        return ListView(
          children: [
            SizedBox(
              height: constraints.maxHeight > 720
                  ? constraints.maxHeight - 24
                  : 720,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 3,
                    child: ListView(
                      children: [
                        if (widget.chartVisible) chart,
                        if (widget.chartVisible) const SizedBox(height: 10),
                        details,
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ListView(
                      children: [
                        tickets,
                        const SizedBox(height: 10),
                        trailing,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<Map<String, dynamic>> _quoteRows() {
    final raw = _board?['quotes'] ?? _comparison?['quotes'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((row) => row.cast<String, dynamic>())
          .toList();
    }
    return const [];
  }

  List<Map<String, dynamic>> _srShadowRows() {
    if (!_srShadow) return const [];
    final bySymbol = <String, Map<String, dynamic>>{};
    for (final row in [..._quoteRows(), ..._rows(_board)]) {
      final candidate = row['sr_shadow'];
      final id = row['instrument_id']?.toString();
      final stats = row['sr_shadow_stats'];
      if (id == null || stats is! Map) continue;
      bySymbol[id] = {
        'instrument_id': id,
        'candidate': candidate is Map
            ? candidate.cast<String, dynamic>()
            : null,
        'stats': stats.cast<String, dynamic>(),
      };
    }
    final rows = bySymbol.values.toList()
      ..sort(
        (a, b) => ((b['candidate'] as Map?)?['setup_time']?.toString() ?? '')
            .compareTo(
              (a['candidate'] as Map?)?['setup_time']?.toString() ?? '',
            ),
      );
    return rows;
  }

  Future<void> _setSrShadow(bool value) async {
    setState(() => _srShadow = value);
    final prefs = _prefsHold ?? await SharedPreferences.getInstance();
    _prefsHold = prefs;
    await prefs.setBool('sr-shadow-mode', value);
    await _load(force: true);
  }

  List<Widget> _follow(
    Map<String, dynamic> shown,
    Map<String, dynamic>? overall,
  ) {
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
            ready ? 'Ready to place ${actionLabel(action)}' : 'Plan',
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
          ),
          InkWell(
            onTap: () => _copySymbol(shown['instrument_id']),
            borderRadius: BorderRadius.circular(6),
            child: Text(
              '${shown['instrument_id']}',
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                color: Color(0xFFD4A853),
              ),
            ),
          ),
          StatusPill(label: actionLabel(action), tone: actionTone(action)),
          if (shown['trust_label'] != null || shown['trust_score'] != null)
            StatusPill(
              label: trustPillLabel(shown),
              tone: trustTone(shown['trust_tone']),
            ),
          Text(
            _appearedLabel(shown),
            style: const TextStyle(color: Color(0xFF8B98A5)),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Text(
        shown['plan']?.toString() ??
            'You place this trade yourself. No order is sent.',
      ),
      if (shown['trust_note'] != null) ...[
        const SizedBox(height: 4),
        Text(
          shown['trust_note'].toString(),
          style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
        ),
      ],
      if (widget.style == 'liquidity' &&
          shown['heatmap'] is List &&
          (shown['heatmap'] as List).isNotEmpty) ...[
        const SizedBox(height: 12),
        _heatmap(shown),
      ],
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _level('Entry', entry, null, const Color(0xFFD4A853), action),
          _level('SL', shown['stop'], entry, const Color(0xFFFF5D73), action),
          _level('TP1', shown['tp1'], entry, const Color(0xFF3DD68C), action),
          _level('TP2', shown['tp2'], entry, const Color(0xFF7DCEA0), action),
          _level('TP3', shown['tp3'], entry, const Color(0xFF5DADE2), action),
        ],
      ),
      const SizedBox(height: 12),
      _recordCard(
        shown['instrument_id']?.toString() ?? '',
        (shown['record'] as Map?)?.cast<String, dynamic>(),
        overall,
      ),
      const SizedBox(height: 12),
    ];
  }

  Widget _heatmap(Map<String, dynamic> shown) {
    final raw = shown['heatmap'];
    final levels = raw is List
        ? raw
              .whereType<Map>()
              .map((row) => row.cast<String, dynamic>())
              .toList()
        : <Map<String, dynamic>>[];
    if (levels.isEmpty) {
      return const Text(
        'The liquidity heatmap has no stacked level on this symbol yet.',
      );
    }
    final entry = shown['entry'];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Liquidity heatmap',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Brighter levels were touched more often. A ready trade sweeps one of the hotter levels, not a single swing.',
          ),
          const SizedBox(height: 8),
          for (final level in levels)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${level['side'] == 'BSL' ? 'Buy-side' : 'Sell-side'}  ${pretty(level['price'])}  ·  ${pretty(level['touches'])} touches${_heatMark(level, entry)}',
                style: TextStyle(
                  fontWeight: _nearEntry(level['price'], entry)
                      ? FontWeight.w700
                      : FontWeight.w400,
                  color: _nearEntry(level['price'], entry)
                      ? const Color(0xFFD4A853)
                      : const Color(0xFFC5CED6),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _touchLine(Object? value) {
    final count = value is num ? value.round() : 0;
    return 'Heatmap · $count ${count == 1 ? 'touch' : 'touches'}';
  }

  bool _nearEntry(Object? price, Object? entry) {
    if (price is! num || entry is! num || entry == 0) return false;
    return (price - entry).abs() / entry.abs() < 0.0008;
  }

  String _heatMark(Map<String, dynamic> level, Object? entry) {
    return _nearEntry(level['price'], entry) ? '  ·  swept level' : '';
  }

  Widget _recordCard(
    String symbol,
    Map<String, dynamic>? record,
    Map<String, dynamic>? overall,
  ) {
    final item = record ?? const <String, dynamic>{};
    final all = overall ?? const <String, dynamic>{};
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$symbol track record',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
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
          Text(
            'All symbols: ${pretty(all['sl'])} stops hit, ${pretty(all['tp'])} targets hit.',
          ),
          const SizedBox(height: 4),
          const Text(
            'A target is the furthest of TP1, TP2, and TP3 reached before the stop. If one candle touches both, it counts as a stop.',
          ),
        ],
      ),
    );
  }

  Widget _count(String label, Object? value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          pretty(value ?? 0),
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }

  Widget _level(
    String name,
    Object? price,
    Object? entry,
    Color color,
    String? action,
  ) {
    return InkWell(
      onTap: price == null ? null : () => _copyLevel(name, price),
      child: Container(
        width: 148,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1A2A),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.7)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              pretty(price),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              name == 'Entry'
                  ? 'Tap to copy'
                  : _resultLabel(price, entry, action),
              style: TextStyle(
                color: _resultLabel(price, entry, action).startsWith('Win')
                    ? const Color(0xFF3DD68C)
                    : color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Map<String, dynamic>> _readyRows() {
    return _freshReadyRowsFrom(_orders);
  }

  bool _isMetalFocus(Map<String, dynamic> row) {
    if (row['metal_focus'] == true) return true;
    const metals = {'XAUUSD', 'XAGUSD'};
    return metals.contains(row['instrument_id']?.toString());
  }

  DateTime _newestStamp(Map<String, dynamic> row) {
    final raw =
        row['setup_time']?.toString() ?? row['candle_time']?.toString() ?? '';
    return DateTime.tryParse(raw)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }

  void _sortNewestFirst(List<Map<String, dynamic>> rows) {
    rows.sort((a, b) {
      final byTime = _newestStamp(b).compareTo(_newestStamp(a));
      if (byTime != 0) return byTime;
      final metalOrder = (_isMetalFocus(b) ? 1 : 0).compareTo(
        _isMetalFocus(a) ? 1 : 0,
      );
      if (metalOrder != 0) return metalOrder;
      final leftTrust = a['trust_score'] is num
          ? (a['trust_score'] as num).toDouble()
          : -1;
      final rightTrust = b['trust_score'] is num
          ? (b['trust_score'] as num).toDouble()
          : -1;
      return rightTrust.compareTo(leftTrust);
    });
  }

  List<Map<String, dynamic>> _freshReadyRowsFrom(
    Iterable<Map<String, dynamic>> rows,
  ) {
    final available = _keepBestPerPair(
      rows.where((row) => _showInList(row) && !_needsUpdate(row)).toList(),
    );
    _sortNewestFirst(available);
    return available;
  }

  List<Map<String, dynamic>> _readyRowsFrom(
    Iterable<Map<String, dynamic>> rows,
  ) {
    return _freshReadyRowsFrom(rows);
  }

  List<Map<String, dynamic>> _trailingRows() {
    final rows = _orders.where((row) {
      final status = _todoStatus[_tradeId(row)] ?? 'open';
      final placed = status == 'placed' || status == 'tp2';
      if (!_needsUpdate(row) && !placed) return false;
      if (!_deskEnabled(row)) return false;
      if (!_isHome) {
        final style = row['style']?.toString() ?? 'liquidity';
        if (style != widget.style) return false;
      }
      if (!_sessionAllows(row)) return false;
      return status != 'rejected';
    }).toList();
    _sortNewestFirst(rows);
    return rows;
  }

  Widget _ticketBoard(int columns) {
    final available = _readyRows();
    final cards = <Widget>[];
    if (columns == 1) {
      cards.addAll(available.map(_todoCard));
    } else {
      for (var index = 0; index < available.length; index += columns) {
        cards.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var offset = 0; offset < columns; offset++) ...[
                  if (offset > 0) const SizedBox(width: 8),
                  Expanded(
                    child: index + offset < available.length
                        ? _todoCard(available[index + offset], pad: false)
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        );
      }
    }
    final since = _clearedAt == null ? null : _pktLabel(_clearedAt!);
    final book = _board?['book_label']?.toString();
    final scope = book != null && book.isNotEmpty
        ? book
        : _isHome
        ? (_isWeekendPkt
              ? widget.weekendSession
                    ? 'Home · weekend session: BTCUSD and ETHUSD.'
                    : 'Home · weekend session is off.'
              : 'Home · newest ready tickets. Trailing SL/TP stays in the right panel.')
        : (_isWeekendPkt
              ? widget.weekendSession
                    ? 'This desk · weekend session on.'
                    : 'This desk · weekend session off.'
              : 'This desk · newest ready first. Trailing updates stay on the right.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _isHome
              ? 'Ready · ${available.length}'
              : 'Ready · ${available.length}',
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '$scope ${since == null ? '' : 'Cleared $since. '}Newest first.',
          style: const TextStyle(
            color: Color(0xFF8B98A5),
            height: 1.3,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final desk in const [
              ['focus', 'Desk 1'],
              ['focus2', 'Desk 2'],
              ['wide1', 'Desk 3'],
              ['wide2', 'Desk 4'],
            ])
              TextButton(
                onPressed: () {
                  final path = Uri.base.path;
                  if (path.contains('/liquidity-pro-webapp')) {
                    final origin = Uri.base.origin;
                    openLink('$origin/liquidity-pro-webapp/${desk[0]}/');
                    return;
                  }
                  final next = Map<String, String>.from(Uri.base.queryParameters);
                  next['book'] = desk[0];
                  openLink(Uri.base.replace(queryParameters: next).toString());
                },
                child: Text(desk[1]),
              ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            StatusPill(
              label: _isHome
                  ? '${widget.enabled.length} DESKS'
                  : (widget.style).toUpperCase(),
              tone: 'live',
            ),
            if (_isWeekendPkt)
              StatusPill(
                label: widget.weekendSession ? 'WEEKEND ON' : 'WEEKEND OFF',
                tone: widget.weekendSession ? 'live' : 'muted',
              ),
            const StatusPill(label: 'NEWEST FIRST', tone: 'wait'),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                'Copy → place in broker → Placed',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  color: Color(0xFF8B98A5),
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _orders.isEmpty && _clearedAt != null
                  ? null
                  : _clearFromNow,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              child: const Text('Clear'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (available.isEmpty)
          Panel(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Nothing ready yet',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 4),
                Text(
                  _emptyReadyCopy(),
                  style: const TextStyle(
                    color: Color(0xFF8B98A5),
                    height: 1.3,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ...cards,
        _srShadowPanel(),
        const SizedBox(height: 8),
        _heldPanel(),
        const SizedBox(height: 8),
        _accuracyPanel(),
        const SizedBox(height: 8),
        _historyPanel(available),
      ],
    );
  }

  Widget _srShadowPanel() {
    if (!_srShadow) return const SizedBox.shrink();
    final allRows = _srShadowRows();
    final rows = allRows.where((row) => row['candidate'] is Map).toList();
    var closed = 0;
    var wins = 0;
    var weightedR = 0.0;
    for (final row in allRows) {
      final stats = row['stats'] as Map<String, dynamic>;
      final count = stats['closed'] is num
          ? (stats['closed'] as num).toInt()
          : 0;
      closed += count;
      wins += stats['wins'] is num ? (stats['wins'] as num).toInt() : 0;
      if (stats['average_r'] is num)
        weightedR += (stats['average_r'] as num).toDouble() * count;
    }
    final rate = closed == 0
        ? '—'
        : '${(wins * 100 / closed).toStringAsFixed(1)}%';
    final averageR = closed == 0
        ? '—'
        : '${(weightedR / closed).toStringAsFixed(2)}R';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Panel(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'S/R shadow · ${rows.length} candidates',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            const SizedBox(height: 3),
            Text(
              'Yahoo-mirror M15 replay: $closed closed · WR $rate · avg $averageR. Same-candle stop/target counts as a stop; this is not Exness execution data.',
              style: const TextStyle(
                color: Color(0xFF8B98A5),
                height: 1.3,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 6),
            if (rows.isEmpty)
              const Text(
                'No recent support/resistance rejection candidates. They never enter Ready or trigger alerts.',
                style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
              )
            else
              for (final row in rows.take(12))
                _srShadowCard(
                  row['instrument_id'].toString(),
                  row['candidate'] as Map<String, dynamic>,
                  row['stats'] as Map<String, dynamic>,
                ),
            if (rows.length > 12)
              Text(
                'Plus ${rows.length - 12} more pairs',
                style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }

  Widget _srShadowCard(
    String symbol,
    Map<String, dynamic> candidate,
    Map<String, dynamic> stats,
  ) {
    final buy = candidate['action'] == 'BUY';
    final color = buy ? const Color(0xFF3DD68C) : const Color(0xFFFF5D73);
    final closed = stats['closed'] ?? 0;
    final rate = stats['win_rate'] is num
        ? '${((stats['win_rate'] as num) * 100).toStringAsFixed(1)}%'
        : '—';
    return Container(
      margin: const EdgeInsets.only(top: 5),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1A2A),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Wrap(
        spacing: 9,
        runSpacing: 3,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '$symbol ${candidate['action']} · ${candidate['touches']} touches',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
          Text(
            'Entry ${pretty(candidate['entry'])}  SL ${pretty(candidate['stop'])}  TP ${pretty(candidate['tp1'])}',
            style: const TextStyle(fontSize: 11),
          ),
          Text(
            'RR ${pretty(candidate['rr1'])} · replay $rate / $closed',
            style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _trailingPanel() {
    final rows = _trailingRows();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Placed and trailing · ${rows.length}',
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Placed tickets stay here. The same pair and side stays off Ready until this trade needs a trail update, the opposite side appears, or you tap Clear.',
          style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12, height: 1.3),
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          const Panel(
            padding: EdgeInsets.all(10),
            child: Text(
              'No trailing updates right now. When a placed trade needs SL/TP revised, it appears here.',
              style: TextStyle(
                color: Color(0xFF8B98A5),
                fontSize: 12,
                height: 1.35,
              ),
            ),
          )
        else
          for (final row in rows) _trailCard(row),
      ],
    );
  }

  Widget _heldPanel() {
    final held = _heldRows();
    if (held.isEmpty) return const SizedBox.shrink();
    final early = held
        .where((row) => row['early_entry_available'] == true)
        .toList();
    final gated = held
        .where((row) => row['early_entry_available'] != true)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (early.isNotEmpty) _earlyEntryPanel(early),
        if (gated.isNotEmpty) ...[
          for (final row in gated)
            _SignalFrame(
              signalId: 'behind:${_tradeId(row)}',
              cue: _soundCue,
              onFrame: _onSignalFrame,
              child: const SizedBox.shrink(),
            ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: _readyRows().isEmpty && early.isEmpty,
            title: Text(
              'Behind ready · ${gated.length}',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
            ),
            subtitle: const Text(
              'Stays only while the setup can still become Ready. It leaves on its own when that is no longer true.',
              style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _clearBehindReady,
                  child: const Text('Clear behind ready'),
                ),
              ),
              for (final row in gated) _heldCard(row),
            ],
          ),
        ],
      ],
    );
  }

  Widget _earlyEntryPanel(List<Map<String, dynamic>> rows) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF211A09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE6B35A), width: 1.6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'EARLY ENTRY WATCH · ${rows.length}',
            style: const TextStyle(
              color: Color(0xFFE6B35A),
              fontWeight: FontWeight.w900,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 3),
          const Text(
            'Unconfirmed setups that already pass the desk’s sample, win-rate, risk, reward-to-risk, fresh-quote, and late-price checks. If you choose to start small, only add after this same setup appears in Ready. Early entries are not counted in the Ready win rate.',
            style: TextStyle(
              color: Color(0xFFC5CED6),
              fontSize: 11,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 7),
          for (final row in rows.take(12)) _earlyEntryCard(row),
          if (rows.length > 12)
            Text(
              'Plus ${rows.length - 12} more candidates',
              style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
            ),
        ],
      ),
    );
  }

  Widget _earlyEntryCard(Map<String, dynamic> row) {
    final side = row['early_entry_side']?.toString() ?? '—';
    final earlyRow = {...row, 'action': side, 'early_entry': true};
    final tone = side == 'BUY'
        ? const Color(0xFF3DD68C)
        : const Color(0xFFFF5D73);
    final frameId = 'early:${_tradeId(earlyRow)}';
    return _SignalFrame(
      key: ValueKey(frameId),
      signalId: frameId,
      cue: _soundCue,
      onFrame: _onSignalFrame,
      child: Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1420),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: tone.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${row['instrument_id']}',
                style: TextStyle(
                  color: tone,
                  fontWeight: FontWeight.w900,
                  fontSize: 15,
                ),
              ),
              StatusPill(label: side, tone: actionTone(side)),
              const StatusPill(label: 'UNCONFIRMED', tone: 'wait'),
              if (row['trust_label'] != null || row['trust_score'] != null)
                StatusPill(
                  label: trustPillLabel(row),
                  tone: trustTone(row['trust_tone']),
                ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${row['style_label'] ?? 'Desk'} · desk WR ${_winLabel(row)} · live ${pretty(row['price'])} · ${_dashboardSeenLabel(row)}',
            style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
          ),
          if (_deliveryLine(row).isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              _deliveryLine(row),
              style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 10),
            ),
          ],
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              _levelChip(
                'Entry',
                row['entry'],
                const Color(0xFFD4A853),
                row: earlyRow,
                compact: true,
              ),
              _levelChip(
                'SL',
                row['stop'],
                const Color(0xFFFF5D73),
                entry: row['entry'],
                action: side,
                row: earlyRow,
                compact: true,
              ),
              _levelChip(
                'TP1',
                row['tp1'],
                const Color(0xFF3DD68C),
                entry: row['entry'],
                action: side,
                row: earlyRow,
                compact: true,
              ),
              _levelChip(
                'TP2',
                row['tp2'],
                const Color(0xFF7DCEA0),
                entry: row['entry'],
                action: side,
                row: earlyRow,
                compact: true,
              ),
              _levelChip(
                'TP3',
                row['tp3'],
                const Color(0xFF5DADE2),
                entry: row['entry'],
                action: side,
                row: earlyRow,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _copyTicket(earlyRow),
              icon: const Icon(Icons.copy, size: 16),
              label: Text('Copy $side starter levels'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF8A6820),
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          Text(
            row['plan']?.toString() ?? 'Waiting for the desk confirmation.',
            style: const TextStyle(
              color: Color(0xFF8B98A5),
              fontSize: 11,
              height: 1.3,
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _heldCard(Map<String, dynamic> row) {
    final action = row['action']?.toString();
    final explicitSide = row['early_entry_side']?.toString();
    final entry = row['entry'];
    final stop = row['stop'];
    final side = explicitSide == 'BUY' || explicitSide == 'SELL'
        ? explicitSide
        : entry is num && stop is num && stop < entry
        ? 'BUY'
        : entry is num && stop is num
        ? 'SELL'
        : null;
    final gate = row['gate']?.toString();
    final detail = row['gate_detail']?.toString();
    final reason = gate != null
        ? 'Held by $gate${detail == null || detail.isEmpty ? '' : ' · $detail'}'
        : 'Waiting for a cleaner confirmation';
    final selected = row['instrument_id']?.toString() == _selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openSignal(row),
        child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                InkWell(
                  onTap: () => _copySymbol(row['instrument_id']),
                  borderRadius: BorderRadius.circular(4),
                  child: Text(
                    '${row['instrument_id']}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFD4A853),
                    ),
                  ),
                ),
                if (side != null)
                  StatusPill(label: '$side SETUP', tone: actionTone(side)),
                StatusPill(
                  label: actionLabel(action),
                  tone: actionTone(action),
                ),
                if (row['unconfirmed_label'] != null)
                  StatusPill(
                    label: row['unconfirmed_label'].toString(),
                    tone: 'wait',
                  ),
                if (row['reliability_label'] != null)
                  StatusPill(
                    label: row['reliability_label'].toString(),
                    tone: 'live',
                  ),
                if (row['style']?.toString() == 'position')
                  const StatusPill(label: 'POSITION', tone: 'live'),
                if (row['trust_label'] != null || row['trust_score'] != null)
                  StatusPill(
                    label: trustPillLabel(row),
                    tone: trustTone(row['trust_tone']),
                  ),
                if (gate != null)
                  StatusPill(label: 'GATE ${gate.toUpperCase()}', tone: 'wait'),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${row['style_label'] ?? 'Desk'} · ${_winLabel(row)} · ${_dashboardSeenLabel(row)} · $reason${selected ? ' · chart open' : ''}',
              style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                _levelChip(
                  'Entry',
                  row['entry'],
                  const Color(0xFFD4A853),
                  row: row,
                  compact: true,
                ),
                _levelChip(
                  'SL',
                  row['stop'],
                  const Color(0xFFFF5D73),
                  entry: row['entry'],
                  action: action,
                  row: row,
                  compact: true,
                ),
                _levelChip(
                  'TP1',
                  row['tp1'],
                  const Color(0xFF3DD68C),
                  entry: row['entry'],
                  action: action,
                  row: row,
                  compact: true,
                ),
                _levelChip(
                  'TP2',
                  row['tp2'],
                  const Color(0xFF7DCEA0),
                  entry: row['entry'],
                  action: action,
                  row: row,
                  compact: true,
                ),
                _levelChip(
                  'TP3',
                  row['tp3'],
                  const Color(0xFF5DADE2),
                  entry: row['entry'],
                  action: action,
                  row: row,
                  compact: true,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _copyHeldLevels(row),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy held reference levels'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                OutlinedButton(
                  onPressed: () => _dismissBehind(_tradeId(row)),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    foregroundColor: const Color(0xFF8B98A5),
                  ),
                  child: const Text('Remove'),
                ),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _historyPanel(List<Map<String, dynamic>> readyRows) {
    final readyIds = {for (final row in readyRows) _tradeId(row)};
    final query = (_historyQuery.trim().isNotEmpty ? _historyQuery : _pairQuery)
        .trim()
        .toUpperCase();
    final saved = _history.where((row) {
      if (!_isWatchedExnessSymbol(row)) return false;
      final id = row['id']?.toString() ?? _tradeId(row);
      if (readyIds.contains(id)) return false;
      if (!_deskEnabled(row)) return false;
      if (!_isHome && (row['style']?.toString() ?? 'liquidity') != widget.style) {
        return false;
      }
      return true;
    }).toList();
    final past = saved.where((row) {
      if (query.isEmpty) return true;
      final symbol = row['instrument_id']?.toString().toUpperCase() ?? '';
      final action = row['action']?.toString().toUpperCase() ?? '';
      final style = (row['style_label'] ?? row['style'] ?? '')
          .toString()
          .toUpperCase();
      return symbol.contains(query) ||
          action.contains(query) ||
          style.contains(query);
    }).toList();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      initiallyExpanded: false,
      title: Text(
        'Signal history · ${saved.length}',
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
      ),
      subtitle: const Text(
        'Saved until you clear history. Open to search.',
        style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
      ),
      children: [
        Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Search any pair, side, or desk.',
          style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
        ),
        const SizedBox(height: 6),
        TextField(
          onChanged: (value) => setState(() => _historyQuery = value),
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Search history (e.g. USDZAR, BUY, gold)',
            isDense: true,
            filled: true,
            fillColor: const Color(0xFF0A1A2A),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _historyQuery.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(() => _historyQuery = ''),
                    icon: const Icon(Icons.close, size: 16),
                  ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: saved.isEmpty ? null : _clearSignalHistory,
            child: const Text('Clear signal history'),
          ),
        ),
        if (saved.isEmpty)
          const Panel(
            child: Text(
              'No removed signals yet. Ready tickets are saved here when they expire, clear, or get placed.',
            ),
          )
        else if (past.isEmpty)
          const Panel(child: Text('No saved signals match that search.'))
        else
          for (final row in past) _historyCard(row),
      ],
        ),
      ],
    );
  }

  Widget _historyCard(Map<String, dynamic> row) {
    final status = row['status']?.toString() ?? 'expired';
    final action = row['action']?.toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openSignal(row),
        child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  actionLabel(action),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                InkWell(
                  onTap: () => _copySymbol(row['instrument_id']),
                  borderRadius: BorderRadius.circular(4),
                  child: Text(
                    '${row['instrument_id']}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFD4A853),
                    ),
                  ),
                ),
                StatusPill(
                  label: actionLabel(action),
                  tone: actionTone(action),
                ),
                if (row['style']?.toString() == 'position')
                  const StatusPill(label: 'POSITION', tone: 'live'),
                StatusPill(
                  label: status.toUpperCase(),
                  tone: status == 'placed' ? 'live' : 'muted',
                ),
                if (row['trust_label'] != null || row['trust_score'] != null)
                  StatusPill(
                    label: trustPillLabel(row),
                    tone: trustTone(row['trust_tone']),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${row['style_label'] ?? 'Desk'} · ${_winLabel(row)} · ${_appearedLabel(row)} · tap for chart',
              style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
            ),
            const SizedBox(height: 6),
            Text(
              'Entry ${_copyPrice(row['entry'])}   SL ${_copyPrice(row['stop'])}   TP1 ${_copyPrice(row['tp1'])}   TP2 ${_copyPrice(row['tp2'])}   TP3 ${_copyPrice(row['tp3'])}',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => _copyTicket({...row, 'stop': row['stop']}),
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copy ticket'),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _details(
    Map<String, dynamic>? shown,
    Widget pairs,
    Widget tools,
    List<Widget> follow,
  ) {
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Pairs and backtest tools'),
      children: [pairs, const SizedBox(height: 12), ...follow, tools],
    );
  }

  Widget _todoCard(Map<String, dynamic> row, {bool pad = true}) {
    final id = _tradeId(row);
    final status = _todoStatus[id] ?? 'open';
    final selected =
        row['instrument_id']?.toString() == _selected &&
        (row['style']?.toString() ?? widget.style) == widget.style;
    final action = row['action']?.toString();
    final isBuy = action == 'BUY';
    final isSell = action == 'SELL';
    final actionColor = isBuy
        ? const Color(0xFF3DD68C)
        : isSell
        ? const Color(0xFFFF5D73)
        : const Color(0xFFE6B35A);
    final sideLabel = isBuy
        ? 'BUY'
        : isSell
        ? 'SELL'
        : actionLabel(action);
    final rr = row['rr1'];
    final symbol = row['instrument_id']?.toString() ?? '';
    return _SignalFrame(
      key: ValueKey(_tradeId(row)),
      signalId: _tradeId(row),
      cue: _soundCue,
      onFrame: _onSignalFrame,
      child: Padding(
      padding: EdgeInsets.only(bottom: pad ? 6 : 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? const Color(0xFFD4A853)
                : (row['style']?.toString() == 'position')
                ? const Color(0xFF7EB6FF)
                : actionColor.withValues(alpha: 0.85),
            width: selected || row['style']?.toString() == 'position' ? 2 : 1.4,
          ),
          color: (row['style']?.toString() == 'position')
              ? const Color(0xFF7EB6FF).withValues(alpha: 0.14)
              : actionColor.withValues(alpha: 0.08),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openSignal(row),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: actionColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(8),
                ),
                child: InkWell(
                  onTap: () => _copySymbol(symbol, row: row),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(8),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Row(
                      children: [
                        Text(
                          sideLabel,
                          style: const TextStyle(
                            color: Color(0xFF061018),
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.6,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            symbol,
                            style: const TextStyle(
                              color: Color(0xFF061018),
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              height: 1,
                            ),
                          ),
                        ),
                        Text(
                          _rate(row['win_rate']),
                          style: const TextStyle(
                            color: Color(0xFF061018),
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _timeLeftLabel(row),
                          style: TextStyle(
                            color: (_timeLeft(row)?.inMinutes ?? 99) <= 5
                                ? const Color(0xFF5A1020)
                                : const Color(
                                    0xFF061018,
                                  ).withValues(alpha: 0.8),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (_isMetalFocus(row))
                          const StatusPill(label: 'METALS', tone: 'live'),
                        if (row['style']?.toString() == 'position')
                          const StatusPill(label: 'POSITION', tone: 'live'),
                        StatusPill(
                          label: trustPillLabel(row),
                          tone: trustTone(row['trust_tone']),
                        ),
                        Text(
                          '${row['style_label'] ?? 'Liquidity'}${rr is num ? ' · RR ${rr.toStringAsFixed(2)}' : ''}',
                          style: const TextStyle(
                            color: Color(0xFFD4A853),
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          _appearedLabel(row),
                          style: const TextStyle(
                            color: Color(0xFF8B98A5),
                            fontSize: 11,
                          ),
                        ),
                        if (_deliveryLine(row).isNotEmpty)
                          Text(
                            _deliveryLine(row),
                            style: const TextStyle(
                              color: Color(0xFF8B98A5),
                              fontSize: 10,
                            ),
                          ),
                        if (row['style'] == 'liquidity' &&
                            row['heat_touches'] != null)
                          Text(
                            _touchLine(row['heat_touches']),
                            style: const TextStyle(
                              color: Color(0xFF8B98A5),
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        _levelChip(
                          'Entry',
                          row['entry'],
                          const Color(0xFFD4A853),
                          row: row,
                          compact: true,
                        ),
                        _levelChip(
                          'SL',
                          status == 'open'
                              ? row['original_stop'] ?? row['stop']
                              : row['stop'],
                          const Color(0xFFFF5D73),
                          entry: row['entry'],
                          action: action,
                          row: row,
                          compact: true,
                        ),
                        _levelChip(
                          'TP1',
                          row['tp1'],
                          const Color(0xFF3DD68C),
                          entry: row['entry'],
                          action: action,
                          row: row,
                          compact: true,
                        ),
                        _levelChip(
                          'TP2',
                          row['tp2'],
                          const Color(0xFF7DCEA0),
                          entry: row['entry'],
                          action: action,
                          row: row,
                          compact: true,
                        ),
                        _levelChip(
                          'TP3',
                          row['tp3'],
                          const Color(0xFF5DADE2),
                          entry: row['entry'],
                          action: action,
                          row: row,
                          compact: true,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (status == 'open')
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: () => _copyTicket(row),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                              ),
                              child: Text(
                                'Copy $sideLabel',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: FilledButton(
                              onPressed: () => _setTodo(id, 'placed'),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                              ),
                              child: const Text(
                                'Placed',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton(
                            onPressed: () => _openTrade(row),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                            ),
                            child: const Text(
                              'Chart',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          const SizedBox(width: 4),
                          OutlinedButton(
                            onPressed: () => _rejectTrade(id),
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                            ),
                            child: const Text(
                              'Skip',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              status == 'tp2'
                                  ? 'Stop at TP1 · aim TP3'
                                  : status == 'be' || status == 'tp1'
                                  ? 'Stop at entry · aim TP2'
                                  : 'Placed · waiting for trail',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xFF8B98A5),
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _setTodo(id, 'open'),
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _trailCard(Map<String, dynamic> row) {
    final id = _tradeId(row);
    final stage = row['manage_stage']?.toString();
    final updateStop = row['manage_stop'] ?? row['stop'];
    final updateAim = row['manage_aim'] ?? row['tp2'];
    final updateTitle = stage == 'aim_tp3'
        ? 'Revise SL to TP1 · next aim TP3'
        : 'Revise SL to break even · next aim TP2';
    final action = row['action']?.toString();
    final isBuy = action == 'BUY';
    final isSell = action == 'SELL';
    final actionColor = isBuy
        ? const Color(0xFF3DD68C)
        : isSell
        ? const Color(0xFFFF5D73)
        : const Color(0xFFE6B35A);
    final sideLabel = isBuy
        ? 'BUY'
        : isSell
        ? 'SELL'
        : actionLabel(action);
    final symbol = row['instrument_id']?.toString() ?? '';
    final frameId = '${_tradeId(row)}:${row['manage_stage']}';
    return _SignalFrame(
      key: ValueKey(frameId),
      signalId: frameId,
      cue: _soundCue,
      onFrame: _onSignalFrame,
      child: Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFD4A853), width: 1.5),
          color: const Color(0xFF1A160C),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _ackSignalSound(row),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(
                  color: actionColor.withValues(alpha: 0.2),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(8),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: actionColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        sideLabel,
                        style: const TextStyle(
                          color: Color(0xFF061018),
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        symbol,
                        style: TextStyle(
                          color: actionColor,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const StatusPill(label: 'TRAIL', tone: 'wait'),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      updateTitle,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${row['style_label'] ?? 'Desk'} · ${row['trail'] ?? 'Update stop and target in the broker.'}',
                      style: const TextStyle(
                        color: Color(0xFF8B98A5),
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _copyButton(
                      'New SL',
                      updateStop,
                      const Color(0xFFFF5D73),
                      entry: row['entry'],
                      action: action,
                      row: row,
                    ),
                    _copyButton(
                      'Next TP',
                      updateAim,
                      const Color(0xFF3DD68C),
                      entry: row['entry'],
                      action: action,
                      row: row,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () =>
                                _setTodo(id, stage == 'aim_tp3' ? 'tp2' : 'be'),
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: const Text(
                              'SL / TP revised',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton(
                          onPressed: () => _openTrade(row),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text(
                            'Chart',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _levelChip(
    String name,
    Object? price,
    Color color, {
    Object? entry,
    String? action,
    Map<String, dynamic>? row,
    bool compact = false,
  }) {
    final text = _copyPrice(price);
    final result = _resultLabel(price, entry, action);
    return InkWell(
      onTap: text.isEmpty ? null : () => _copyLevel(name, price, row: row),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        constraints: BoxConstraints(minWidth: compact ? 72 : 96),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: compact ? 6 : 8,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF07111F),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.7), width: 1.2),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w800,
                fontSize: compact ? 10 : 11,
                letterSpacing: 0.2,
              ),
            ),
            Text(
              text.isEmpty ? '—' : text,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: compact ? 13 : 15,
              ),
            ),
            if (!compact && result.isNotEmpty)
              Text(
                result,
                style: TextStyle(
                  color: result.startsWith('Win')
                      ? const Color(0xFF3DD68C)
                      : color,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _copyButton(
    String name,
    Object? price,
    Color color, {
    Object? entry,
    String? action,
    Map<String, dynamic>? row,
  }) {
    final text = _copyPrice(price);
    final result = _resultLabel(price, entry, action);
    final resultColor = result.startsWith('Win')
        ? const Color(0xFF3DD68C)
        : const Color(0xFFFF5D73);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: text.isEmpty
              ? null
              : () => _copyLevel(name, price, row: row),
          style: OutlinedButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(
                  name,
                  style: TextStyle(color: color, fontWeight: FontWeight.w700),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      text.isEmpty ? '—' : text,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (result.isNotEmpty)
                      Text(
                        result,
                        style: TextStyle(
                          color: resultColor,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.copy, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chartPanel() {
    final chart = _chart;
    if (chart == null) {
      return const SizedBox(
        height: 150,
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'No ready trade chart',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              SizedBox(height: 6),
              Text(
                'Entry, SL, and TP levels appear here only when the same valid trade is visible in Ready to place.',
              ),
            ],
          ),
        ),
      );
    }
    final quote =
        (chart['quote'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final symbol = chart['instrument_id']?.toString() ?? '';
    final vendor = quote['vendor_symbol']?.toString() ?? 'Yahoo Finance';
    final desk =
        chart['ticket_style']?.toString() ??
        chart['style_label']?.toString() ??
        '';
    final timeframe = chart['timeframe']?.toString() ?? '';
    return SizedBox(
      height: 420,
      child: Panel(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$symbol · $desk${timeframe.isEmpty ? '' : ' · $timeframe'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              'Yahoo Finance $vendor public price · ${quote['status'] ?? 'unknown'} · not the Exness quote',
              style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
            ),
            if (quote['note'] != null)
              Text(
                quote['note'].toString(),
                style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
              ),
            const SizedBox(height: 4),
            Expanded(
              child: StrategyChart(
                key: ValueKey('$symbol-${chart['ticket_style']}-$_trail'),
                payload: chart,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _pct(Object? value) {
    if (value is! num) return '—';
    return '${(value * 100).toStringAsFixed(0)}%';
  }

  String _winLabel(Map<String, dynamic> row) {
    final win = _pct(row['win_rate']);
    final expected = _pct(row['expected_win_rate'] ?? row['recent_win_rate'] ?? row['win_rate']);
    final need = _pct(row['required_win_rate']);
    final rr = row['rr1'];
    final reward = rr is num ? ' · RR ${rr.toStringAsFixed(2)}' : '';
    return 'Win rate $win · expected $expected · need $need$reward';
  }

  Widget _accuracyPanel() {
    final raw = _board?['strategies'];
    if (raw is! List || raw.isEmpty) return const SizedBox.shrink();
    final rows = raw.whereType<Map>().map((row) => row.cast<String, dynamic>()).where((row) {
      final closed = row['closed_trades'];
      return closed is num && closed > 0;
    }).toList();
    if (rows.isEmpty) {
      if (_board?['position_pending'] == true) {
        return const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Position stats are still loading.',
            style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
          ),
        );
      }
      return const SizedBox.shrink();
    }
    var closed = 0;
    var wins = 0.0;
    var expectancy = 0.0;
    var weight = 0;
    for (final row in rows) {
      final n = (row['closed_trades'] as num).toInt();
      final rate = row['win_rate'];
      final avg = row['expectancy'];
      closed += n;
      if (rate is num) wins += rate * n;
      if (avg is num) {
        expectancy += avg * n;
        weight += n;
      }
    }
    final winRate = closed > 0 ? wins / closed : null;
    final avgExpectancy = weight > 0 ? expectancy / weight : null;
    String pct(num? value) => value == null ? '—' : '${(value * 100).toStringAsFixed(1)}%';
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      initiallyExpanded: false,
      title: const Text(
        'Backtest so far · current rules',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
      ),
      children: [
        Panel(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Walk-forward on the loaded candles. Win rate ${pct(winRate)} on $closed closed trades. Average closed result ${avgExpectancy == null ? '—' : '${avgExpectancy.toStringAsFixed(3)}%'}. First target is 2R.' ,
            style: const TextStyle(color: Color(0xFFC5CED6), fontSize: 12, height: 1.35),
          ),
          if (_board?['position_pending'] == true) ...[
            const SizedBox(height: 6),
            const Text(
              'Position stats are still loading.',
              style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
            ),
          ],
          const SizedBox(height: 6),
          for (final row in rows)
            Text(
              '${row['style_label'] ?? row['style']} · win ${pct(row['win_rate'] is num ? row['win_rate'] as num : null)} · ${row['closed_trades']} closed · TP1 ${_pct(row['tp1_rate'])} · expectancy ${row['expectancy'] is num ? (row['expectancy'] as num).toStringAsFixed(3) : '—'}%${row['expectancy_r'] is num ? ' · ${(row['expectancy_r'] as num).toStringAsFixed(2)}R' : ''}',
              style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11, height: 1.35),
            ),
        ],
      ),
        ),
      ],
    );
  }

  Widget _pairGrid(List<Map<String, dynamic>> rows, bool wide) {
    const pin = [
      'XAUUSD',
      'XAGUSD',
      'BTCUSD',
      'ETHUSD',
      'EURUSD',
      'GBPUSD',
      'USDJPY',
      'USOIL',
      'US30',
      'USTEC',
      'US500',
    ];
    final query = _pairQuery.trim().toUpperCase();
    rows =
        [...rows].where((row) {
          if (query.isEmpty) return true;
          final id = row['instrument_id']?.toString().toUpperCase() ?? '';
          return id.contains(query);
        }).toList()..sort((a, b) {
          int readyRank(Map<String, dynamic> row) {
            final action = row['action']?.toString();
            if (action == 'BUY' || action == 'SELL') return 0;
            if (action == 'WAITING_FOR_CONFIRMATION') return 1;
            return 2;
          }

          int quoteRank(Map<String, dynamic> row) {
            final status = (row['quote_status'] ?? row['data_status'])
                ?.toString();
            if (status == 'live') return 0;
            if (status == 'delayed') return 1;
            if (status == 'stale') return 2;
            return 3;
          }

          int place(Map<String, dynamic> row) {
            final index = pin.indexOf(row['instrument_id']?.toString() ?? '');
            return index < 0 ? pin.length : index;
          }

          final byReady = readyRank(a).compareTo(readyRank(b));
          if (byReady != 0) return byReady;
          final byQuote = quoteRank(a).compareTo(quoteRank(b));
          if (byQuote != 0) return byQuote;
          final byPin = place(a).compareTo(place(b));
          if (byPin != 0) return byPin;
          return (a['instrument_id']?.toString() ?? '').compareTo(
            b['instrument_id']?.toString() ?? '',
          );
        });
    final ready = rows
        .where((row) => row['action'] == 'BUY' || row['action'] == 'SELL')
        .length;
    final gated = rows.where((row) => row['gate'] != null).length;
    final homeScope = _isHome;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          homeScope
              ? '$ready ready / manage updates · ${rows.length} listed'
              : '$ready ready to place · ${rows.length} pairs',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          homeScope
              ? 'Home lists ready tickets and manage updates across desks — not every watched pair. Open a desk to browse the full universe for that strategy.'
              : (_board?['instruction']?.toString() ??
                    'You place the trade. Nothing is sent to a broker.'),
          style: const TextStyle(color: Color(0xFF8B98A5)),
        ),
        if (!homeScope && gated > 0) ...[
          const SizedBox(height: 4),
          Text(
            '$gated pair${gated == 1 ? '' : 's'} held by accuracy gates (shown as waiting).',
            style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
          ),
        ],
        const SizedBox(height: 8),
        TextField(
          onChanged: (value) => setState(() => _pairQuery = value),
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: homeScope
                ? 'Search ready tickets'
                : 'Search pairs (e.g. EUR, GOLD, BTC)',
            isDense: true,
            filled: true,
            fillColor: const Color(0xFF0A1A2A),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _pairQuery.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    onPressed: () => setState(() => _pairQuery = ''),
                    icon: const Icon(Icons.close, size: 16),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          Panel(
            child: Text(
              homeScope
                  ? 'No ready or manage-update tickets match that search.'
                  : 'No pairs match that search.',
            ),
          )
        else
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: row['instrument_id']?.toString() == _selected
                            ? const Color(0xFF123A56)
                            : const Color(0xFF0A1A2A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: row['action'] == 'BUY'
                              ? const Color(0xFF3DD68C)
                              : row['action'] == 'SELL'
                              ? const Color(0xFFFF5D73)
                              : row['gate'] != null
                              ? const Color(0xFFE6B84D)
                              : const Color(0xFF1B3A55),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${row['instrument_id']}  ${actionLabel(row['action']?.toString())}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            pretty(row['price'] ?? row['entry']),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                              letterSpacing: -0.2,
                            ),
                          ),
                          Text(
                            row['gate'] != null
                                ? 'Gate ${row['gate']}: ${row['gate_detail'] ?? 'held back'}'
                                : (row['action'] == 'BUY' ||
                                      row['action'] == 'SELL')
                                ? 'SL ${_resultLabel(row['stop'], row['entry'], row['action']?.toString())}  TP1 ${_resultLabel(row['tp1'], row['entry'], row['action']?.toString())}'
                                : (row['quote_status'] ??
                                          row['data_status'] ??
                                          'quote')
                                      .toString(),
                            style: TextStyle(
                              fontSize: 11,
                              color: row['gate'] != null
                                  ? const Color(0xFFE6B84D)
                                  : const Color(0xFF8B98A5),
                            ),
                          ),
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
    final metrics =
        (_backtest?['metrics'] as Map?)?.cast<String, dynamic>() ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Move the stop after TP1',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Once TP1 is hit, the stop moves to entry. Once TP2 is hit, the stop moves to TP1, so the trade can still reach TP3.',
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Trail the stop'),
                value: _trail,
                onChanged: (value) {
                  setState(() => _trail = value);
                  _load(force: true);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Support/resistance shadow mode'),
                subtitle: const Text(
                  'Show tight-stop support/resistance candidates and replay results. They stay out of Ready and alerts.',
                ),
                value: _srShadow,
                onChanged: _setSrShadow,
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
              Text(
                'Backtest ${_board?['style_label'] ?? ''} ${_selected ?? ''}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                _trail
                    ? 'The stop moves after TP1, then again after TP2. If one candle touches the stop and a target, it counts as a stop.'
                    : 'The first target closes the trade. If one candle touches the stop and a target, it counts as a stop.',
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _testing || _selected == null
                    ? null
                    : _backtestSelected,
                child: Text(_testing ? 'Running' : 'Backtest this symbol'),
              ),
              if (_backtestError != null) ...[
                const SizedBox(height: 8),
                Text(_backtestError!),
              ],
              if (_backtest != null) ...[
                const SizedBox(height: 10),
                Text('Data ${_backtest!['data_status']}'),
                Text(
                  'Trades ${pretty(metrics['total_trades'])}    closed ${pretty(metrics['closed_trades'])}',
                ),
                Text(
                  '\$1,000 becomes ${pretty(metrics['account_end'])} after these trades',
                ),
                Text(
                  'Stops hit ${pretty(metrics['sl_hit'])}    targets hit ${pretty(metrics['tp_hit'])}',
                ),
                Text(
                  'TP1 ${pretty(metrics['tp1_hit'])}    TP2 ${pretty(metrics['tp2_hit'])}    TP3 ${pretty(metrics['tp3_hit'])}',
                ),
                Text(
                  'Win rate ${_rate(metrics['win_rate'])}    expectancy ${pretty(metrics['expectancy'])}%    ${metrics['expectancy_r'] is num ? (metrics['expectancy_r'] as num).toStringAsFixed(2) : '—'}R    payoff ${metrics['payoff'] is num ? (metrics['payoff'] as num).toStringAsFixed(2) : '—'}',
                ),
                Text(
                  'Net ${pretty(metrics['net_profit'])}    max drawdown ${_rate(metrics['max_drawdown_fraction'])}',
                ),
                if (metrics['ratio_note'] != null)
                  Text(metrics['ratio_note'].toString()),
                for (final note
                    in (_backtest!['assumptions'] as List? ?? const []))
                  Text(note.toString()),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Alerts',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                _alertPermission == 'granted'
                    ? 'Background watch is on. The long siren plays after the Ready card is on screen. Early Entry uses a short beep. Both keep going until you place, skip, or the ticket expires.'
                    : 'Allow alerts once, then tap the page so the browser unlocks sound. The siren waits until its card is visible.',
              ),
              const SizedBox(height: 6),
              Text(
                _audioState == 'running'
                    ? 'Sound is unlocked.'
                    : 'Sound is blocked until you tap or click the page once.',
                style: TextStyle(
                  color: _audioState == 'running'
                      ? const Color(0xFF3DD68C)
                      : const Color(0xFFE6B35A),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _alertWatchNote(),
                style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
              ),
              if (_latencyLog.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  'Signal timing',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                ),
                for (final line in _latencyLog)
                  Text(
                    line,
                    style: const TextStyle(color: Color(0xFF8B98A5), fontSize: 11),
                  ),
              ],
              const SizedBox(height: 6),
              const Text(
                'Big moves alone are not enough — a desk still needs its pattern, next-bar hold, live quote, and accuracy gates. Keep LiquidityPro open (or installed) with Always-on watch, or the browser cannot check every few seconds after you quit.',
                style: TextStyle(color: Color(0xFF8B98A5), fontSize: 12),
              ),
              const SizedBox(height: 10),
              if (_alertPermission != 'granted')
                FilledButton(
                  onPressed: _enableAlerts,
                  child: const Text('Allow alerts'),
                ),
            ],
          ),
        ),
        if (shown != null) ...[
          const SizedBox(height: 12),
          Text(
            'Last ${pretty(shown['price'])}  ${shown['vendor_symbol'] ?? ''}  ${shown['data_status'] ?? ''}',
          ),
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

class _PendingAlert {
  const _PendingAlert({
    required this.sound,
    required this.title,
    required this.body,
    required this.tag,
    required this.row,
  });

  final String sound;
  final String title;
  final String body;
  final String tag;
  final Map<String, dynamic> row;
}

/// Reports after the card has been included in a rendered frame.
class _SignalFrame extends StatefulWidget {
  const _SignalFrame({
    super.key,
    required this.signalId,
    required this.cue,
    required this.onFrame,
    required this.child,
  });

  final String signalId;
  final int cue;
  final ValueChanged<String> onFrame;
  final Widget child;

  @override
  State<_SignalFrame> createState() => _SignalFrameState();
}

class _SignalFrameState extends State<_SignalFrame> {
  int _armedCue = -1;
  String? _armedId;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(_SignalFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cue != widget.cue || oldWidget.signalId != widget.signalId) {
      _arm();
    }
  }

  void _arm() {
    final cue = widget.cue;
    final id = widget.signalId;
    if (_armedCue == cue && _armedId == id) return;
    _armedCue = cue;
    _armedId = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.cue != cue || widget.signalId != id) return;
      widget.onFrame(id);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
