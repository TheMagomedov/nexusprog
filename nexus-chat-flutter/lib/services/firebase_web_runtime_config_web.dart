// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:convert';
import 'dart:html' as html;
import 'dart:js' as js;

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

  static const _firebaseRequiredFields = {
    'apiKey': 'apiKey',
    'appId': 'appId',
    'messagingSenderId': 'messagingSenderId',
    'projectId': 'projectId',
  };

  bool get firebaseConfigured =>
      apiKey.isNotEmpty &&
      appId.isNotEmpty &&
      messagingSenderId.isNotEmpty &&
      projectId.isNotEmpty;

  bool get vapidConfigured => vapidKey.isNotEmpty;

  List<String> get firebaseMissingFields {
    final values = <String, String>{
      'apiKey': apiKey,
      'appId': appId,
      'messagingSenderId': messagingSenderId,
      'projectId': projectId,
    };
    return _firebaseRequiredFields.keys
        .where((field) => values[field]?.isEmpty ?? true)
        .toList(growable: false);
  }

  List<String> get pushMissingFields {
    final missing = <String>[...firebaseMissingFields];
    if (vapidKey.isEmpty) missing.add('vapidKey');
    return List<String>.unmodifiable(missing);
  }

  static FirebaseWebRuntimeConfig current() {
    final config = _globalObject('NEXUS_FIREBASE_CONFIG');
    return FirebaseWebRuntimeConfig(
      apiKey: _readConfigString(config, 'apiKey'),
      appId: _readConfigString(config, 'appId'),
      messagingSenderId: _readConfigString(config, 'messagingSenderId'),
      projectId: _readConfigString(config, 'projectId'),
      authDomain: _readConfigString(config, 'authDomain'),
      storageBucket: _readConfigString(config, 'storageBucket'),
      measurementId: _readConfigString(config, 'measurementId'),
      vapidKey: _readConfigString(config, 'vapidKey').isNotEmpty
          ? _readConfigString(config, 'vapidKey')
          : _globalString('NEXUS_FIREBASE_VAPID_KEY'),
    );
  }

  static Future<FirebaseWebRuntimeConfig> fetchCurrent() async {
    final local = current();
    try {
      final raw = await html.HttpRequest.getString(
        '/api/public/firebase-web-config',
      );
      final remote = _fromRemoteJson(jsonDecode(raw));
      final merged = _mergeConfig(primary: local, fallback: remote);
      _writeGlobalConfig(merged);
      return merged;
    } catch (_) {
      return local;
    }
  }
}

FirebaseWebRuntimeConfig _fromRemoteJson(Object? value) {
  if (value is! Map) return const FirebaseWebRuntimeConfig();
  final config = value['config'];
  if (config is Map) {
    return FirebaseWebRuntimeConfig(
      apiKey: _readMapString(config, 'apiKey'),
      appId: _readMapString(config, 'appId'),
      messagingSenderId: _readMapString(config, 'messagingSenderId'),
      projectId: _readMapString(config, 'projectId'),
      authDomain: _readMapString(config, 'authDomain'),
      storageBucket: _readMapString(config, 'storageBucket'),
      measurementId: _readMapString(config, 'measurementId'),
      vapidKey: _readMapString(config, 'vapidKey').isNotEmpty
          ? _readMapString(config, 'vapidKey')
          : _readMapString(value, 'vapidKey'),
    );
  }
  return FirebaseWebRuntimeConfig(
    apiKey: _readMapString(value, 'apiKey'),
    appId: _readMapString(value, 'appId'),
    messagingSenderId: _readMapString(value, 'messagingSenderId'),
    projectId: _readMapString(value, 'projectId'),
    authDomain: _readMapString(value, 'authDomain'),
    storageBucket: _readMapString(value, 'storageBucket'),
    measurementId: _readMapString(value, 'measurementId'),
    vapidKey: _readMapString(value, 'vapidKey'),
  );
}

FirebaseWebRuntimeConfig _mergeConfig({
  required FirebaseWebRuntimeConfig primary,
  required FirebaseWebRuntimeConfig fallback,
}) {
  return FirebaseWebRuntimeConfig(
    apiKey: primary.apiKey.isNotEmpty ? primary.apiKey : fallback.apiKey,
    appId: primary.appId.isNotEmpty ? primary.appId : fallback.appId,
    messagingSenderId: primary.messagingSenderId.isNotEmpty
        ? primary.messagingSenderId
        : fallback.messagingSenderId,
    projectId: primary.projectId.isNotEmpty
        ? primary.projectId
        : fallback.projectId,
    authDomain: primary.authDomain.isNotEmpty
        ? primary.authDomain
        : fallback.authDomain,
    storageBucket: primary.storageBucket.isNotEmpty
        ? primary.storageBucket
        : fallback.storageBucket,
    measurementId: primary.measurementId.isNotEmpty
        ? primary.measurementId
        : fallback.measurementId,
    vapidKey: primary.vapidKey.isNotEmpty
        ? primary.vapidKey
        : fallback.vapidKey,
  );
}

void _writeGlobalConfig(FirebaseWebRuntimeConfig config) {
  js.context['NEXUS_FIREBASE_CONFIG'] = js.JsObject.jsify({
    'apiKey': config.apiKey,
    'appId': config.appId,
    'messagingSenderId': config.messagingSenderId,
    'projectId': config.projectId,
    'authDomain': config.authDomain,
    'storageBucket': config.storageBucket,
    'measurementId': config.measurementId,
    'vapidKey': config.vapidKey,
  });
  js.context['NEXUS_FIREBASE_VAPID_KEY'] = config.vapidKey;
}

Object? _globalObject(String name) {
  if (!js.context.hasProperty(name)) return null;
  return js.context[name];
}

String _globalString(String name) {
  if (!js.context.hasProperty(name)) return '';
  return _clean(js.context[name]);
}

String _readConfigString(Object? config, String name) {
  if (config == null) return '';
  if (config is Map) return _clean(config[name]);
  if (config is js.JsObject && config.hasProperty(name)) {
    return _clean(config[name]);
  }
  return '';
}

String _readMapString(Map<dynamic, dynamic> config, String name) {
  return _clean(config[name]);
}

String _clean(Object? value) {
  if (value == null) return '';
  return value.toString().trim();
}
