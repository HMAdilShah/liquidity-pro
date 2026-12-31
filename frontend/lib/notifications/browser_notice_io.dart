Future<void> requestSignalPermission() async {}

Future<String> enableBackgroundAlerts() async => 'unsupported';

String alertPermission() => 'unsupported';

void pingAlertWorker() {}

void configureReadyAlerts(Set<String> enabled, bool weekendSession, [String sound = 'siren', String trendlineTf = 'M15']) {}

void syncAlertDismissals(Set<String> ids) {}

void syncPlacedSides(Set<String> sides) {}

void playReadySound([String name = 'siren', String signalId = '']) {}

String browserAudioState() => 'unsupported';

void listenWorkerSignals(void Function(List<String> ids, String sound) handler) {}

void publishWatchBoard(String payload) {}

void stopReadySound() {}

void showSignalNotice(String title, String body, [String tag = 'liquiditypro-ready']) {}

void listenAlertDismissals(void Function(String id) handler) {}

Map<String, dynamic>? workerWatchStatus() => null;
