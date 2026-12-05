import 'dart:js_interop';

@JS()
extension type WatchStatus._(JSObject _) implements JSObject {
  external JSBoolean get wanted;
  external JSBoolean get awake;
  external JSBoolean get visible;
  external JSBoolean get standalone;
  external JSString get permission;
}

@JS()
extension type LiquidityWatch._(JSObject _) implements JSObject {
  external JSPromise<WatchStatus> start();
  external WatchStatus stop();
  external WatchStatus status();
}

@JS('liquidityWatch')
external LiquidityWatch? get liquidityWatch;

Future<Map<String, Object?>> startAlwaysOnWatch() async {
  final watch = liquidityWatch;
  if (watch == null) {
    return {'wanted': false, 'awake': false, 'visible': true, 'standalone': false, 'permission': 'unsupported'};
  }
  final status = await watch.start().toDart;
  return _mapStatus(status);
}

Map<String, Object?> stopAlwaysOnWatch() {
  final watch = liquidityWatch;
  if (watch == null) {
    return {'wanted': false, 'awake': false, 'visible': true, 'standalone': false, 'permission': 'unsupported'};
  }
  return _mapStatus(watch.stop());
}

Map<String, Object?> alwaysOnWatchStatus() {
  final watch = liquidityWatch;
  if (watch == null) {
    return {'wanted': false, 'awake': false, 'visible': true, 'standalone': false, 'permission': 'unsupported'};
  }
  return _mapStatus(watch.status());
}

Map<String, Object?> _mapStatus(WatchStatus status) {
  return {
    'wanted': status.wanted.toDart,
    'awake': status.awake.toDart,
    'visible': status.visible.toDart,
    'standalone': status.standalone.toDart,
    'permission': status.permission.toDart,
  };
}
