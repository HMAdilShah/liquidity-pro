import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

@JS('liquidityChart.mount')
external void _mountChart(JSString elementId, JSString payload);

class StrategyChart extends StatefulWidget {
  const StrategyChart({super.key, required this.payload});

  final Map<String, dynamic> payload;

  @override
  State<StrategyChart> createState() => _StrategyChartState();
}

class _StrategyChartState extends State<StrategyChart> {
  static int _sequence = 0;
  late final String _viewType;
  late final String _elementId;

  @override
  void initState() {
    super.initState();
    _sequence += 1;
    _elementId = 'lp-chart-$_sequence';
    _viewType = 'lp-chart-view-$_sequence';
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      return web.HTMLDivElement()
        ..id = _elementId
        ..style.width = '100%'
        ..style.height = '100%';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _draw());
  }

  @override
  void didUpdateWidget(covariant StrategyChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.payload != widget.payload) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _draw());
    }
  }

  int _attempts = 0;

  void _draw() {
    if (!mounted) return;
    if (web.document.getElementById(_elementId) == null) {
      _attempts += 1;
      if (_attempts < 40) {
        Future<void>.delayed(const Duration(milliseconds: 50), _draw);
      }
      return;
    }
    _attempts = 0;
    _mountChart(_elementId.toJS, jsonEncode(widget.payload).toJS);
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
