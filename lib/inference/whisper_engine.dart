import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../core/app_exception.dart';
import '../storage/models.dart';
import 'inference_engine.dart';

/// Real whisper.cpp engine bridged to Kotlin (WhisperNative) → JNI →
/// libvoicewhisper.so built with the Android NDK.
class WhisperEngine implements InferenceEngine {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/whisper');

  int _handle = 0;
  String? _modelId;
  String _systemInfo = '';

  @override
  String get name => 'whisper.cpp (JNI)';

  @override
  bool get isAvailable => true;

  @override
  bool get isLoaded => _handle != 0;

  @override
  String? get loadedModelId => _modelId;

  String get systemInfo => _systemInfo;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (_handle != 0) await unload();
    if (model.format != 'ggml' && model.format != 'gguf') {
      throw AppException('این مدل با موتور Whisper سازگار نیست',
          detail: 'فرمت ${model.format} — فقط GGML/GGUF پشتیبانی می‌شود');
    }
    try {
      final handle = await _channel.invokeMethod<int>('init', {
        'path': model.path,
        'threads': config.threads,
      });
      if (handle == null || handle == 0) {
        throw AppException('بارگذاری مدل Whisper ناموفق بود',
            detail: 'فایل «${model.displayName}» قابل خواندن نیست یا GGML معتبر نیست');
      }
      _handle = handle;
      _modelId = model.id;
    } on PlatformException catch (e) {
      throw AppException('بارگذاری مدل Whisper ناموفق بود', detail: e.message);
    } on MissingPluginException {
      throw AppException('پل بومی Whisper فقط روی اندروید در دسترس است');
    }
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (_handle == 0) {
      throw AppException('هیچ مدل Whisper بارگذاری نشده است');
    }
    if (samples.isEmpty) {
      return const InferenceResult(text: '');
    }
    final stopwatch = Stopwatch()..start();
    try {
      final live = config.live;
      final result = await _channel.invokeMethod<Map>('transcribe', {
        'handle': _handle,
        'samples': samples,
        'language': language,
        'prompt': initialPrompt,
        'threads': config.threads,
        // Live slices always use greedy decoding (best_of = 1).
        'beamSize': live ? 1 : config.beamSize,
        'temperature': live ? 0.0 : config.temperature,
        'singleSegment': live,
        'noContext': true,
      });
      stopwatch.stop();
      final map = (result ?? const {}).cast<Object?, Object?>();
      final text = (map['text'] as String?)?.trim() ?? '';
      final segments = <TranscriptionSegment>[];
      final rawSegments = map['segments'];
      if (rawSegments is List) {
        for (final item in rawSegments) {
          if (item is Map) {
            final m = item.cast<Object?, Object?>();
            segments.add(TranscriptionSegment(
              t0Ms: (m['t0'] as num?)?.toInt() ?? 0,
              t1Ms: (m['t1'] as num?)?.toInt() ?? 0,
              text: (m['text'] as String?) ?? '',
            ));
          }
        }
      }
      return InferenceResult(
        text: text,
        segments: segments,
        language: (map['language'] as String?) ?? '',
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } on PlatformException catch (e) {
      throw AppException('رونویسی ناموفق بود', detail: e.message);
    } on MissingPluginException {
      throw AppException('پل بومی Whisper فقط روی اندروید در دسترس است');
    }
  }

  Future<String> fetchSystemInfo() async {
    if (_systemInfo.isNotEmpty) return _systemInfo;
    try {
      _systemInfo = await _channel.invokeMethod<String>('systemInfo') ?? '';
    } catch (_) {
      _systemInfo = '';
    }
    return _systemInfo;
  }

  @override
  Future<void> unload() async {
    final handle = _handle;
    _handle = 0;
    _modelId = null;
    if (handle == 0) return;
    try {
      await _channel.invokeMethod('free', {'handle': handle});
    } on MissingPluginException {
      // nothing to free on non-Android hosts
    } catch (_) {
      // native free failures should never crash the UI
    }
  }
}
