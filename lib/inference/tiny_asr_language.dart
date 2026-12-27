/// Language resolution for engines that need exactly one fixed language per
/// recognition (TinyASR native and audio.cpp TinyASR GGUF never auto-detect the
/// language from audio; they only know the languages of the loaded pack).
///
/// The app's [LanguageMode] maps to `'auto' | 'fa' | 'en' | 'fa-en'`; this
/// resolver turns that into a code the loaded pack actually supports, or
/// returns null with a clear mismatch message.
class TinyAsrLanguage {
  TinyAsrLanguage._();

  static const Set<String> _fa = {
    'fa', 'fa-ir', 'fas', 'per', 'pes', 'persian', 'farsi', 'فارسی',
  };
  static const Set<String> _en = {'en', 'en-us', 'en-gb', 'eng', 'english'};

  static String? _pick(List<String> available, Set<String> targets) {
    final lower = available.map((l) => l.toLowerCase()).toList();
    // Exact match first.
    for (var i = 0; i < available.length; i++) {
      if (targets.contains(lower[i])) return available[i];
    }
    // Variant / region prefix (fa-IR, en-GB, uz-Cyrl …).
    for (var i = 0; i < available.length; i++) {
      final code = lower[i];
      for (final t in targets) {
        if (code.startsWith('$t-') || code.startsWith('${t}_')) return available[i];
      }
    }
    return null;
  }

  /// Resolves the requested language against a pack's language list.
  ///
  /// - `auto` / empty → Persian when the pack has it, otherwise the pack's
  ///   first language (Persian-first app default).
  /// - `fa` / `fa-en` → Persian; `en` → English.
  /// - Returns null when the pack has no matching language (mismatch).
  static String? resolve(String requested, List<String> available) {
    if (available.isEmpty) return null;
    final req = requested.trim().toLowerCase();
    if (req.isEmpty || req == 'auto') {
      return _pick(available, _fa) ?? available.first;
    }
    if (req == 'fa-en' || req == 'codeswitch') {
      return _pick(available, _fa) ?? _pick(available, _en) ?? available.first;
    }
    if (_fa.contains(req)) return _pick(available, _fa);
    if (_en.contains(req)) return _pick(available, _en);
    final direct = _pick(available, {req});
    if (direct != null) return direct;
    final head = req.split(RegExp(r'[-_]')).first;
    return _pick(available, {head});
  }

  /// Persian message for a language/pack mismatch.
  static String mismatchDetail(String requested, List<String> available) {
    final want = (requested.trim().isEmpty || requested.trim().toLowerCase() == 'auto')
        ? 'تشخیص خودکار'
        : requested;
    return 'زبان درخواستی: $want — زبان‌های این پک: ${available.join(', ')}';
  }
}
