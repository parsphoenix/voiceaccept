import '../hf_hub/hf_api.dart';

class PyTorchFallbackResult {
  final String repoId;
  final List<HfModelSummary> alternatives;
  final String messageFa;
  final bool canConvertLocally;

  const PyTorchFallbackResult({
    required this.repoId,
    required this.alternatives,
    required this.messageFa,
    this.canConvertLocally = false,
  });
}

/// Handles raw PyTorch / safetensors repos: never crashes, queries Hugging Face
/// for community-converted GGUF / ONNX equivalents and explains the situation.
class PyTorchResolver {
  final HfClient client;

  PyTorchResolver(this.client);

  Future<PyTorchFallbackResult> resolve(String repoId, {bool isMobile = true}) async {
    List<HfModelSummary> alternatives = const [];
    try {
      alternatives = await client.findCompatibleAlternatives(repoId);
    } catch (_) {
      alternatives = const [];
    }
    final message = isMobile
        ? 'این مخزن وزن خام PyTorch دارد و روی گوشی اجرا نمی‌شود. '
            '${alternatives.isEmpty ? 'هیچ نسخهٔ GGUF/ONNX آماده‌ای پیدا نشد؛ می‌توانید لینک یک مخزن GGUF را دستی وارد کنید.' : '${alternatives.length} نسخهٔ سازگار GGUF/ONNX پیدا شد؛ یکی را انتخاب کنید.'}'
        : 'این مخزن وزن خام PyTorch دارد. روی ویندوز/لینوکس می‌توانید با ابزار تبدیل محلی '
            '(whisper.cpp / optimum-cli) به GGUF یا ONNX تبدیل کنید یا یکی از نسخه‌های آماده را انتخاب کنید.';
    return PyTorchFallbackResult(
      repoId: repoId,
      alternatives: alternatives,
      messageFa: message,
      canConvertLocally: !isMobile,
    );
  }
}
