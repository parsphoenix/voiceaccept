/// Language mode selector for transcription.
enum LanguageMode { auto, codeSwitch, persian, english }

extension LanguageModeX on LanguageMode {
  String get key => switch (this) {
        LanguageMode.auto => 'auto',
        LanguageMode.codeSwitch => 'codeSwitch',
        LanguageMode.persian => 'persian',
        LanguageMode.english => 'english',
      };

  String get labelFa => switch (this) {
        LanguageMode.auto => 'تشخیص خودکار زبان',
        LanguageMode.codeSwitch => 'خودکار (ترکیبی)',
        LanguageMode.persian => 'فارسی',
        LanguageMode.english => 'انگلیسی',
      };

  String get subtitleFa => switch (this) {
        LanguageMode.auto => 'زبان را از صدا تشخیص بده',
        LanguageMode.codeSwitch =>
          'زبان خودکار تشخیص داده می‌شود و واژه‌های انگلیسی داخل جملهٔ فارسی لاتین می‌مانند. '
              'در TinyASR با مدل تشخیص زبان tinylid جمله‌ها یا واژه‌های انگلیسیِ کامل (یا تکه‌های کوتاه که بین دو مکث گفته شوند) لاتین نوشته می‌شوند؛ '
              'کلمهٔ تکیِ چسبیده وسط جملهٔ فارسیِ روان ممکن است در حالت آفلاین TinyASR هنوز فارسی نوشته شود؛ برای حفظ دقیق تک‌واژه‌های لاتین از Whisper (تشخیص خودکار) یا مدل‌های آنلاین استفاده کنید.',
        LanguageMode.persian => 'فقط متن فارسی',
        LanguageMode.english => 'فقط متن انگلیسی',
      };

  /// Whisper `language` parameter.
  String get whisperLanguage => switch (this) {
        // v1.4.0: the default mixed/auto mode asks Whisper to auto-detect the
        // language while the initial prompt steers English terms to Latin.
        LanguageMode.auto => 'auto',
        LanguageMode.codeSwitch => 'auto',
        LanguageMode.persian => 'fa',
        LanguageMode.english => 'en',
      };

  /// Language code persisted on history rows.
  String get historyLanguage => switch (this) {
        LanguageMode.auto => 'auto',
        LanguageMode.codeSwitch => 'fa-en',
        LanguageMode.persian => 'fa',
        LanguageMode.english => 'en',
      };

  static LanguageMode fromKey(String key) {
    return LanguageMode.values.firstWhere(
      (m) => m.key == key,
      orElse: () => LanguageMode.codeSwitch,
    );
  }
}
