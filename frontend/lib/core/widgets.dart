import 'package:flutter/material.dart';

import 'api_client.dart';

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(12)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: const Color(0xFF0D2033),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF1B3A55)),
      ),
      child: child,
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.tone});

  final String label;
  final String tone;

  @override
  Widget build(BuildContext context) {
    final color = switch (tone) {
      'buy' || 'ok' || 'live' || 'high' => const Color(0xFF3DD68C),
      'sell' || 'bad' => const Color(0xFFFF5D73),
      'wait' || 'sim' || 'solid' || 'thin' => const Color(0xFFE6B35A),
      'unsettled' => const Color(0xFF8B98A5),
      _ => const Color(0xFF8B98A5),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
    );
  }
}

String actionLabel(String? action) {
  return switch (action) {
    'BUY' => 'BUY',
    'SELL' => 'SELL',
    'WAITING_FOR_CONFIRMATION' => 'WAITING',
    _ => 'NO TRADE',
  };
}

String actionTone(String? action) {
  return switch (action) {
    'BUY' => 'buy',
    'SELL' => 'sell',
    'WAITING_FOR_CONFIRMATION' => 'wait',
    _ => 'muted',
  };
}

String trustTone(Object? tone) {
  return switch (tone?.toString()) {
    'high' => 'high',
    'solid' => 'solid',
    'thin' => 'thin',
    'unsettled' => 'unsettled',
    _ => 'muted',
  };
}

String trustPillLabel(Map<String, dynamic> row) {
  final short = row['trust_short']?.toString();
  if (short != null && short.isNotEmpty) return short.toUpperCase();
  final label = row['trust_label']?.toString();
  final score = row['trust_score'];
  if (label != null && label.isNotEmpty && score is num) return '${label.toUpperCase()} ${score.round()}';
  if (label != null && label.isNotEmpty) return label.toUpperCase();
  return 'TRUST —';
}

class RemoteView extends StatelessWidget {
  const RemoteView({super.key, required this.future, required this.builder});

  final Future<Map<String, dynamic>> future;
  final Widget Function(Map<String, dynamic> data) builder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          final error = snapshot.error;
          final message = error is ApiException ? error.message : 'The workstation could not reach the backend.';
          return Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Backend unavailable', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Text(message),
                const SizedBox(height: 8),
                const Text('Check the API address in Settings. An Android device cannot use localhost for a Mac or desktop backend.'),
              ],
            ),
          );
        }
        return builder(snapshot.data ?? const {});
      },
    );
  }
}

String percentFrom(Object? level, Object? entry) {
  if (level is! num || entry is! num || entry == 0) return '—';
  final value = (level - entry) / entry * 100;
  final sign = value > 0 ? '+' : '';
  return '$sign${value.toStringAsFixed(2)}%';
}

String pretty(Object? value) {
  if (value == null) return '—';
  if (value is num) {
    final text = value.toStringAsFixed(value.abs() >= 100 ? 2 : 5);
    return text.replaceFirst(RegExp(r'\.?0+$'), '');
  }
  return value.toString();
}
