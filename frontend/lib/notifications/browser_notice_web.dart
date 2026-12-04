import 'dart:js_interop';

import 'package:web/web.dart';

@JS()
extension type LiquidityAlerts._(JSObject _) implements JSObject {
  external JSPromise<JSString> enable();
  external JSString permission();
  external void ping();
  external void sound(JSString name);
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

void playReadySound([String name = 'chime']) {
  liquidityAlerts?.sound(name.toJS);
}

void showSignalNotice(String title, String body) {
  pingAlertWorker();
}
