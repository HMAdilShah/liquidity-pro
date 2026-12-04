import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../notifications/signal_notices.dart';
import '../features/market_pages.dart';
import '../features/observer_page.dart';
import '../features/system_pages.dart';
import '../features/trade_pages.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.baseUrl, required this.onBaseUrl});

  final String baseUrl;
  final ValueChanged<String> onBaseUrl;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final api = LiquidityApi(widget.baseUrl);
    final pages = <_Destination>[
      _Destination('Dashboard', Icons.dashboard_outlined, DashboardPage(api: api)),
      _Destination('Observer', Icons.visibility_outlined, ObserverPage(api: api)),
      _Destination('Charts', Icons.candlestick_chart_outlined, ChartsPage(api: api)),
      _Destination('Scanner', Icons.radar_outlined, ScannerPage(api: api)),
      _Destination('Liquidity', Icons.water_outlined, LiquidityPage(api: api)),
      _Destination('Signals', Icons.notifications_active_outlined, SignalsPage(api: api)),
      _Destination('Positions', Icons.account_balance_outlined, PositionsPage(api: api)),
      _Destination('Paper', Icons.science_outlined, PaperPage(api: api)),
      _Destination('Backtests', Icons.query_stats_outlined, BacktestPage(api: api)),
      _Destination('Replay', Icons.history_outlined, ReplayPage(api: api)),
      _Destination('Journal', Icons.menu_book_outlined, JournalPage(api: api)),
      _Destination('Analytics', Icons.insights_outlined, AnalyticsPage(api: api)),
      _Destination('Instruments', Icons.list_alt_outlined, InstrumentsPage(api: api)),
      _Destination('Broker', Icons.link_outlined, BrokerPage(api: api)),
      _Destination('Risk', Icons.shield_outlined, RiskPage(api: api)),
      _Destination('Strategy', Icons.rule_outlined, StrategyPage(api: api)),
      _Destination('Research', Icons.biotech_outlined, ResearchPage(api: api)),
      _Destination('News', Icons.newspaper_outlined, NewsPage(api: api)),
      _Destination('Alerts', Icons.alarm_outlined, AlertsPage(api: api)),
      _Destination('Settings', Icons.settings_outlined, SettingsPage(api: api, initialUrl: widget.baseUrl, onSave: widget.onBaseUrl)),
    ];
    final wide = MediaQuery.sizeOf(context).width >= 1040;
    return Scaffold(
      appBar: AppBar(
        title: const Text('LiquidityPro'),
        actions: const [
          Padding(
            padding: EdgeInsets.only(right: 16),
            child: Center(child: Text('Manual trading. Observer only.')),
          ),
        ],
      ),
      drawer: wide
          ? null
          : Drawer(
              child: ListView(
                children: [
                  const DrawerHeader(child: Text('LiquidityPro', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700))),
                  for (var index = 0; index < pages.length; index++)
                    ListTile(
                      leading: Icon(pages[index].icon),
                      title: Text(pages[index].label),
                      selected: index == _index,
                      onTap: () {
                        setState(() => _index = index);
                        Navigator.pop(context);
                      },
                    ),
                ],
              ),
            ),
      body: Row(
        children: [
          if (wide)
            Container(
              width: 220,
              color: const Color(0xFF0E1318),
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  for (var index = 0; index < pages.length; index++)
                    ListTile(
                      dense: true,
                      leading: Icon(pages[index].icon, color: index == _index ? const Color(0xFFD4A853) : const Color(0xFF8B98A5)),
                      title: Text(pages[index].label, style: TextStyle(color: index == _index ? const Color(0xFFE6EDF3) : const Color(0xFF8B98A5))),
                      selected: index == _index,
                      onTap: () => setState(() => _index = index),
                    ),
                ],
              ),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SignalNotices(api: api),
                  Expanded(child: pages[_index].page),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Destination {
  const _Destination(this.label, this.icon, this.page);
  final String label;
  final IconData icon;
  final Widget page;
}
