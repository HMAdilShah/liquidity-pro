import 'dart:math' as math;

import 'package:flutter/material.dart';

class StrategyChart extends StatelessWidget {
  const StrategyChart({super.key, required this.payload});

  final Map<String, dynamic> payload;

  @override
  Widget build(BuildContext context) {
    final candles = (payload['candles'] as List?) ?? const [];
    final decision = (payload['decision'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (candles.isEmpty) {
      return const Center(child: Text('No candles stored for this instrument.'));
    }
    return CustomPaint(
      painter: _CandlePainter(candles.cast<Map>(), decision),
      child: const SizedBox.expand(),
    );
  }
}

class _CandlePainter extends CustomPainter {
  _CandlePainter(this.candles, this.decision);

  final List<Map> candles;
  final Map<String, dynamic> decision;

  @override
  void paint(Canvas canvas, Size size) {
    final levels = (decision['levels'] as Map?) ?? const {};
    final pools = ((decision['liquidity'] as List?) ?? const []).whereType<Map>().where((pool) => pool['untouched'] == true).toList();
    var minPrice = double.infinity;
    var maxPrice = -double.infinity;
    void consider(Object? value) {
      if (value is num) {
        minPrice = math.min(minPrice, value.toDouble());
        maxPrice = math.max(maxPrice, value.toDouble());
      }
    }

    for (final candle in candles) {
      consider(candle['low']);
      consider(candle['high']);
    }
    for (final value in levels.values) {
      consider(value);
    }
    for (final pool in pools.take(8)) {
      consider(pool['price']);
    }
    final span = math.max(0.0001, (maxPrice - minPrice) * 1.12);
    final mid = (maxPrice + minPrice) / 2;
    minPrice = mid - span / 2;
    maxPrice = mid + span / 2;
    double yOf(double price) => size.height - 12 - ((price - minPrice) / (maxPrice - minPrice)) * (size.height - 24);
    final slot = size.width / candles.length;
    final bodyWidth = math.max(1.5, slot * 0.62);
    for (var index = 0; index < candles.length; index++) {
      final candle = candles[index];
      final x = index * slot + slot / 2;
      final open = (candle['open'] as num).toDouble();
      final close = (candle['close'] as num).toDouble();
      final high = (candle['high'] as num).toDouble();
      final low = (candle['low'] as num).toDouble();
      final rising = close >= open;
      final paint = Paint()..color = rising ? const Color(0xFF3DD68C) : const Color(0xFFFF5D73);
      canvas.drawLine(Offset(x, yOf(high)), Offset(x, yOf(low)), paint..strokeWidth = 1.2);
      final top = math.min(yOf(open), yOf(close));
      final height = math.max(1.0, (yOf(open) - yOf(close)).abs());
      canvas.drawRect(Rect.fromLTWH(x - bodyWidth / 2, top, bodyWidth, height), Paint()..color = paint.color);
    }
    void level(String key, Color color, String label) {
      final value = levels[key] ?? decision[key == 'stop' ? 'stop' : key];
      if (value is! num) return;
      final y = yOf(value.toDouble());
      canvas.drawLine(Offset(0, y), Offset(size.width, y), Paint()..color = color..strokeWidth = key == 'entry' || key == 'stop' || key == 'tp1' ? 2 : 1);
      final painter = TextPainter(
        text: TextSpan(text: label, style: TextStyle(color: color, fontSize: 11)),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(8, y - 14));
    }

    level('entry', const Color(0xFFD4A853), 'Entry');
    level('stop', const Color(0xFFFF5D73), 'SL');
    level('tp1', const Color(0xFF3DD68C), 'TP1');
    level('sweep_extreme', const Color(0xFFD4A853), 'Sweep');
    level('reclaim', const Color(0xFF8AB4FF), 'Reclaim');
    level('tp2', const Color(0xFF7DCEA0), 'TP2');
    level('tp3', const Color(0xFF5DADE2), 'TP3');
    for (final pool in pools.take(8)) {
      final price = pool['price'];
      if (price is! num) continue;
      final y = yOf(price.toDouble());
      final color = pool['side'] == 'BSL' ? const Color(0xFF8AB4FF) : const Color(0xFFC792EA);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), Paint()..color = color.withValues(alpha: 0.7)..strokeWidth = 1);
    }
  }

  @override
  bool shouldRepaint(covariant _CandlePainter oldDelegate) => true;
}
