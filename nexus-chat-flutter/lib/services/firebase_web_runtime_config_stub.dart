import 'dart:async';

class FirebaseWebRuntimeConfig {
  const FirebaseWebRuntimeConfig({
    this.apiKey = '',
    this.appId = '',
    this.messagingSenderId = '',
    this.projectId = '',
    this.authDomain = '',
    this.storageBucket = '',
    this.measurementId = '',
    this.vapidKey = '',
  });

  final String apiKey;
  final String appId;
  final String messagingSenderId;
  final String projectId;
  final String authDomain;
  final String storageBucket;
  final String measurementId;
  final String vapidKey;

  bool get firebaseConfigured =>
      apiKey.isNotEmpty &&
      appId.isNotEmpty &&
      messagingSenderId.isNotEmpty &&
      projectId.isNotEmpty;

  bool get vapidConfigured => vapidKey.isNotEmpty;

  List<String> get firebaseMissingFields {
    final missing = <String>[];
    if (apiKey.isEmpty) missing.add('apiKey');
    if (appId.isEmpty) missing.add('appId');
    if (messagingSenderId.isEmpty) missing.add('messagingSenderId');
    if (projectId.isEmpty) missing.add('projectId');
    return List<String>.unmodifiable(missing);
  }

  List<String> get pushMissingFields {
    final missing = <String>[...firebaseMissingFields];
    if (vapidKey.isEmpty) missing.add('vapidKey');
    return List<String>.unmodifiable(missing);
  }

  static FirebaseWebRuntimeConfig current() {
    return const FirebaseWebRuntimeConfig();
  }

  static Future<FirebaseWebRuntimeConfig> fetchCurrent() async {
    return current();
  }
}
