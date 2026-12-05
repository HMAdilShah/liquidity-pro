Future<Map<String, Object?>> startAlwaysOnWatch() async {
  return {'wanted': false, 'awake': false, 'visible': true, 'standalone': false, 'permission': 'unsupported'};
}

Map<String, Object?> stopAlwaysOnWatch() {
  return {'wanted': false, 'awake': false, 'visible': true, 'standalone': false, 'permission': 'unsupported'};
}

Map<String, Object?> alwaysOnWatchStatus() {
  return {'wanted': false, 'awake': false, 'visible': true, 'standalone': false, 'permission': 'unsupported'};
}
