import 'package:flutter/services.dart';

/// Stores cloud provider API keys encrypted at rest (Android Keystore on
/// device). Values never cross logs or settings JSON.
abstract class CloudKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class PlatformCloudKeyStore implements CloudKeyStore {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/secure');

  @override
  Future<String?> read(String key) async {
    try {
      final v = await _channel.invokeMethod<String>('get', {'key': key});
      return (v == null || v.isEmpty) ? null : v;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _channel.invokeMethod('set', {'key': key, 'value': value});
    } on MissingPluginException {
      // non-Android test host
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _channel.invokeMethod('delete', {'key': key});
    } on MissingPluginException {
      // non-Android test host
    }
  }
}

/// In-memory fallback used by unit tests.
class MemoryCloudKeyStore implements CloudKeyStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;

  @override
  Future<void> delete(String key) async => _map.remove(key);
}

String cloudKeyName(String providerId) => 'cloud_key_$providerId';
