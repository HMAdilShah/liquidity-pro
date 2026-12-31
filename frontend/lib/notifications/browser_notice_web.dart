import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart';

@JS('JSON.stringify')
external JSString _jsonStringify(JSAny? value);

@JS()
extension type LiquidityAlerts._(JSObject _) implements JSObject {
  external JSPromise<JSString> enable();
  external JSString permission();
  external void ping();
  external void configure(JSString enabled, JSBoolean weekendSession, [JSString? sound, JSString? trendlineTf]);
  external void dismiss(JSString ids);
  external void placedSides(JSString sides);
  external void sound(JSString name, JSString signalId);
  external void stopSound();
  external void notify(JSString title, JSString body, JSString tag);
  external void setDismissHandler(JSFunction? fn);
  external void setSignalHandler(JSFunction? fn);
  external void publishBoard(JSString payload);
  external JSString audioState();
  external JSAny? get _watchStatus;
}

@JS('liquidityAlerts')
external LiquidityAlerts? get liquidityAlerts;

Future<void> requestSignalPermission() async {
  if (Notification.permission == 'granted' || Notification.permission == 'denied') return;
  await Notification.requestPermission().toDart;
}

Future<String> enableBackgroundAlerts() async {
  final bridge = liquidityAlerts;
  if (bridge == null) {
    await requestSignalPermission();
    return Notification.permission;
  }
  return (await bridge.enable().toDart).toDart;
}

String alertPermission() {
  final bridge = liquidityAlerts;
  if (bridge == null) return Notification.permission;
  return bridge.permission().toDart;
}

void pingAlertWorker() {
  liquidityAlerts?.ping();
}

void configureReadyAlerts(Set<String> enabled, bool weekendSession, [String sound = 'siren', String trendlineTf = 'M15']) {
  liquidityAlerts?.configure(enabled.join(',').toJS, weekendSession.toJS, sound.toJS, trendlineTf.toJS);
}

void syncAlertDismissals(Set<String> ids) {
  liquidityAlerts?.dismiss(ids.join(',').toJS);
}

void syncPlacedSides(Set<String> sides) {
  liquidityAlerts?.placedSides(sides.join(',').toJS);
}

void playReadySound([String name = 'siren', String signalId = '']) {
  liquidityAlerts?.sound(name.toJS, signalId.toJS);
}

String browserAudioState() {
  final bridge = liquidityAlerts;
  if (bridge == null) return 'missing';
  return bridge.audioState().toDart;
}

void listenWorkerSignals(void Function(List<String> ids, String sound) handler) {
  liquidityAlerts?.setSignalHandler(((JSString ids, JSString sound) {
    final parsed = ids.toDart.split(',').where((id) => id.isNotEmpty).toList();
    handler(parsed, sound.toDart);
  }).toJS);
}

void publishWatchBoard(String payload) {
  liquidityAlerts?.publishBoard(payload.toJS);
}

void stopReadySound() {
  liquidityAlerts?.stopSound();
}

void showSignalNotice(String title, String body, [String tag = 'liquiditypro-ready']) {
  // Do not ping the worker here — Home already pings on a timer, and the SW owns sirens.
  liquidityAlerts?.notify(title.toJS, body.toJS, tag.toJS);
}

void listenAlertDismissals(void Function(String id) handler) {
  liquidityAlerts?.setDismissHandler(((JSString id) {
    handler(id.toDart);
  }).toJS);
}

Map<String, dynamic>? workerWatchStatus() {
  final bridge = liquidityAlerts;
  if (bridge == null) return null;
  final raw = bridge._watchStatus;
  if (raw == null) return null;
  try {
    final decoded = jsonDecode(_jsonStringify(raw).toDart);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return null;
}
