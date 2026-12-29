/// One selectable file variant of a curated pack (e.g. quantization choices).
class CuratedVariant {
  final String fileName;
  final double approxSizeMb;
  final String labelFa;

  const CuratedVariant({required this.fileName, required this.approxSizeMb, required this.labelFa});
}

/// Curated "Recommended Starter Packs" pointing to real, verified Hugging Face
/// repos/files (file names and sizes checked against the Hugging Face API).
class CuratedPack {
  final String id;
  final String titleFa;
  final String subtitleFa;
  final String badge;
  final String language;
  final String repoId;
  final String fileName;
  final double approxSizeMb;
  final bool supported; // runs with bundled whisper.cpp runtime as-is
  final bool requiresConversion; // e.g. safetensors only → needs GGML conversion
  final String noteFa;
  final List<String> tags;
  final List<CuratedVariant> variants;
  final String repoUrl;

  /// `'tinyasr'` for the TinyASR packs, `'whisper'` for the Whisper packs.
  final String section;

  const CuratedPack({
    required this.id,
    required this.titleFa,
    required this.subtitleFa,
    required this.badge,
    required this.language,
    required this.repoId,
    required this.fileName,
    required this.approxSizeMb,
    this.supported = true,
    this.requiresConversion = false,
    this.noteFa = '',
    this.tags = const [],
    this.variants = const [],
    String? repoUrl,
    this.section = 'whisper',
  }) : repoUrl = repoUrl ?? 'https://huggingface.co/$repoId';
}

const List<CuratedPack> curatedPacks = [
  // -------------------------------------------------------------------------
  // TinyASR — فوق‌سریع (۶۳M پارامتر، ۳۰–۳۷ مگابایت، آفلاین کامل)
  //
  // v2.2.0: the official `fa.tzf` judge pack (Persian in Persian script +
  // English words in Latin script) is the FIRST entry of the whole catalog —
  // it is the recommended default in onboarding and the base of the Smart
  // Mixed Persian + English mode. Its English companion `en-ru-uk.tzf` comes
  // right below it.
  // -------------------------------------------------------------------------
  CuratedPack(
    id: 'tinyasr-fa-tzf',
    section: 'tinyasr',
    titleFa: 'TinyASR فارسی + انگلیسی ترکیبی — پیشنهادی (‎fa.tzf)',
    subtitleFa: 'پک رسمی fa از TelegramMessenger/TinyASR — فارسی را در خط فارسی و واژه‌های انگلیسی را لاتین می‌نویسد؛ '
        'پایهٔ حالت «دوزبانهٔ هوشمند» (منطق Dictagram) با موتور بومی Rust',
    badge: 'پیشنهاد ویژه',
    language: 'fa',
    repoId: 'TelegramMessenger/TinyASR',
    fileName: 'fa.tzf.gz',
    approxSizeMb: 34.2,
    noteFa: 'حدود ۳۴.۲ مگابایت؛ فایل ‎.tzf.gz هنگام بارگذاری خودکار باز می‌شود و با موتور بومی TinyASR (libtinyasr) '
        'اجرا می‌شود. این پک ‎fa.tzf «قاضی خط» است: فارسی را فارسی و انگلیسی را لاتین می‌نویسد؛ با tinylid زبان را '
        'تشخیص می‌دهد و در حالت «دوزبانهٔ هوشمند» با پک همراه انگلیسی (‎en-ru-uk.tzf یا ‎en-fa.tzf) شکاف‌ها را '
        'پر می‌کند. برای دیکتهٔ فارسی + انگلیسیِ روان، انتخاب اول پیشنهادی است.',
    tags: ['مناسب فارسی', 'پیشنهادی', 'دوزبانهٔ هوشمند', 'فوق‌سریع'],
  ),
  CuratedPack(
    id: 'tinyasr-en-ru-uk-tzf',
    section: 'tinyasr',
    titleFa: 'TinyASR انگلیسی همراه — ‎en-ru-uk (گوش دوم هوشمند)',
    subtitleFa: 'پک رسمی en-ru-uk از TelegramMessenger/TinyASR — همراه اختیاری و پیشنهادی کنار ‎fa.tzf برای '
        'رونویسی دقیق‌تر جمله‌های انگلیسی (en + ru + uk)',
    badge: 'همراه انگلیسی',
    language: 'en',
    repoId: 'TelegramMessenger/TinyASR',
    fileName: 'en-ru-uk.tzf.gz',
    approxSizeMb: 31.9,
    noteFa: 'حدود ۳۱.۹ مگابایت؛ کنار ‎fa.tzf نصب کنید تا در حالت «دوزبانهٔ هوشمند»، متن‌های انگلیسی با مدل '
        'اختصاصی انگلیسی رونویسی شوند، شکاف‌های انگلیسی داخل جملهٔ فارسی با «گوش دوم» پر شوند و آکسان فارسی '
        'در جمله‌های انگلیسی درست تشخیص داده شود. نبودنش اجباری نیست: ‎fa.tzf همچنان انگلیسی را لاتین می‌نویسد '
        'و در صورت نیاز به ‎en-fa.tzf برمی‌گردد.',
    tags: ['انگلیسی', 'همراه پیشنهادی', 'فوق‌سریع'],
  ),
  CuratedPack(
    id: 'tinyasr-en-fa-tzf',
    section: 'tinyasr',
    titleFa: 'TinyASR فارسی + انگلیسی — فوق‌سریع (‎.tzf.gz)',
    subtitleFa: 'پک دوزبانهٔ en-fa از TelegramMessenger/TinyASR — ۶۳M پارامتر با نقطه‌گذاری و حروف بزرگ، موتور بومی Rust',
    badge: 'فوق‌سریع',
    language: 'fa',
    repoId: 'TelegramMessenger/TinyASR',
    fileName: 'en-fa.tzf.gz',
    approxSizeMb: 28.7,
    noteFa: 'حدود ۲۸.۷ مگابایت؛ فایل ‎.tzf.gz هنگام بارگذاری خودکار باز می‌شود و با موتور بومی TinyASR '
        '(libtinyasr) اجرا می‌شود. فارسی و انگلیسی؛ سرعت بسیار بالا روی CPU گوشی.',
    tags: ['مناسب فارسی', 'پیشنهادی', 'فوق‌سریع'],
  ),
  CuratedPack(
    id: 'lombalo-persian-tzf',
    section: 'tinyasr',
    titleFa: 'لومبالو — فارسی دقیق (‎.tzf)',
    subtitleFa: 'فاین‌تون فارسی TinyASR از lombalo/persian-lombalo — WER خودگزارش‌شدهٔ ۴.۹۹٪ روی Neyshekar، ۳۴.۶ مگابایت، GPL-3.0',
    badge: 'فارسی دقیق',
    language: 'fa',
    repoId: 'lombalo/persian-lombalo',
    fileName: 'en-fa.tzf',
    approxSizeMb: 34.6,
    noteFa: 'حدود ۳۴.۶ مگابایت؛ فایل ‎.tzf بدون gz مستقیماً با موتور بومی TinyASR (‎libtinyasr) اجرا می‌شود. '
        'فاین‌تون فارسی (TZF3، بر پایهٔ en-fa) با دقت بالا؛ WER ۴.۹۹٪ و CER ۱.۲۷٪ خودگزارش‌شده است. '
        'پک زبان‌های en و fa را گزارش می‌کند، پس جملات انگلیسی هم با tinylid تشخیص و لاتین نوشته می‌شوند '
        '(روی میزبان با صدای آزمایشی فارسی/انگلیسی/ترکیبی تست شد).',
    tags: ['مناسب فارسی', 'پیشنهادی', 'دقیق', 'فوق‌سریع'],
  ),
  CuratedPack(
    id: 'tinyasr-en-fa-gguf',
    section: 'tinyasr',
    titleFa: 'TinyASR فارسی + انگلیسی — فرمت GGUF (audio.cpp)',
    subtitleFa: 'پک en-fa به قالب GGUF Q4_0 از amx-community/TinyASR-GGUF — با موتور audio.cpp',
    badge: 'GGUF',
    language: 'fa',
    repoId: 'amx-community/TinyASR-GGUF',
    fileName: 'tinyasr-en-fa-q4_0.gguf',
    approxSizeMb: 37.1,
    noteFa: 'حدود ۳۷.۱ مگابایت؛ GGUF با Q4_0 (بدون کوانت مجدد) که با موتور audio.cpp (خانوادهٔ TinyASR) '
        'اجرا می‌شود. فقط پک‌های Zipformer2 مثل همین en-fa در GGUF پشتیبانی می‌شوند؛ پک خالص fa را با ‎.tzf.gz بگیرید.',
    tags: ['مناسب فارسی', 'فرمت GGUF'],
  ),
  // -------------------------------------------------------------------------
  // Whisper — پک‌های GGML/GGUF (whisper.cpp)
  // -------------------------------------------------------------------------
  CuratedPack(
    id: 'givia-turbo-gguf',
    titleFa: 'Whisper Large v3 Turbo فارسی — GGUF آمادهٔ اجرا',
    subtitleFa: 'فاین‌تیون فارسی Givia؛ فایل‌های GGUF واقعی و آمادهٔ اجرا با whisper.cpp',
    badge: 'دقیق‌ترین',
    language: 'fa',
    repoId: 'givia/whisper-large-v3-turbo-persian-gguf',
    fileName: 'whisper-large-v3-turbo-persian-Q4_K_M.gguf',
    approxSizeMb: 511,
    noteFa: 'این فایل‌ها GGUF هستند و مستقیم با موتور whisper.cpp اجرا می‌شوند. '
        'Q4_K_M سبک‌ترین و سریع‌ترین است (۵۱۱ مگابایت)، F16 دقیق‌ترین اما ۱.۵۶ گیگابایت.',
    tags: ['مناسب فارسی', 'پیشنهادی', 'آمادهٔ اجرا'],
    variants: [
      CuratedVariant(fileName: 'whisper-large-v3-turbo-persian-Q4_K_M.gguf', approxSizeMb: 511, labelFa: 'Q4_K_M — سبک و سریع'),
      CuratedVariant(fileName: 'whisper-large-v3-turbo-persian-Q5_K_M.gguf', approxSizeMb: 591, labelFa: 'Q5_K_M — تعادل'),
      CuratedVariant(fileName: 'whisper-large-v3-turbo-persian-Q6_K.gguf', approxSizeMb: 661, labelFa: 'Q6_K — دقیق‌تر'),
      CuratedVariant(fileName: 'whisper-large-v3-turbo-persian-Q8_0.gguf', approxSizeMb: 845, labelFa: 'Q8_0 — دقیق'),
      CuratedVariant(fileName: 'whisper-large-v3-turbo-persian-F16.gguf', approxSizeMb: 1561, labelFa: 'F16 — حداکثر دقت (سنگین)'),
    ],
  ),
  CuratedPack(
    id: 'persian-balanced',
    titleFa: 'فارسی + انگلیسی متعادل',
    subtitleFa: 'Whisper small چندزبانه Q5_1 — تعادل خوب دقت و حجم برای فارسی و انگلیسی',
    badge: 'پیشنهاد ویژه',
    language: 'fa',
    repoId: 'ggerganov/whisper.cpp',
    fileName: 'ggml-small-q5_1.bin',
    approxSizeMb: 181,
    noteFa: 'حدود ۱۹۰ مگابایت؛ روی گوشی‌های ۴ گیگ به بالا روان است. GGML آمادهٔ اجرا.',
    tags: ['مناسب فارسی', 'پیشنهادی'],
  ),
  CuratedPack(
    id: 'armantee-base-persian-ggml',
    titleFa: 'Whisper Base فارسی — GGML آماده و سبک',
    subtitleFa: 'فاین‌تیون فارسی Base با فایل GGML آماده (بدون نیاز به تبدیل)',
    badge: 'سبک‌ترین فارسی',
    language: 'fa',
    repoId: 'armantee/whisper-base-persian-ggml',
    fileName: 'ggml-base-persian-q8_0.bin',
    approxSizeMb: 78,
    noteFa: 'حدود ۷۸ مگابایت؛ GGML آمادهٔ اجرا با whisper.cpp — مناسب گوشی‌های کم‌رم و پاسخ سریع.',
    tags: ['مناسب فارسی', 'آماده و سبک'],
  ),
  CuratedPack(
    id: 'c1tech-small-persian',
    titleFa: 'Whisper Small فارسی — C1Tech',
    subtitleFa: 'فاین‌تیون فارسی Whisper Small (مجموعهٔ model.safetensors حدود ۹۲۲ مگابایت)',
    badge: 'مناسب فارسی',
    language: 'fa',
    repoId: 'C1Tech/whisper_small_persian',
    fileName: 'model.safetensors',
    approxSizeMb: 922,
    supported: false,
    requiresConversion: true,
    noteFa: 'فرمت: safetensors — برای اجرا بعد از دانلود نیاز به تبدیل به GGML دارد '
        '(مثلاً q5_1 حدود ۱۹۰ مگابایت). whisper.cpp فقط GGML/GGUF را بارگذاری می‌کند.',
    tags: ['مناسب فارسی', 'پیشنهادی', 'نیاز به تبدیل'],
  ),
  CuratedPack(
    id: 'c1tech-base-persian',
    titleFa: 'Whisper Base فارسی — C1Tech',
    subtitleFa: 'فاین‌تیون فارسی Whisper Base با ۷۴ میلیون پارامتر (model.safetensors حدود ۲۷۷ مگابایت)',
    badge: 'مناسب فارسی',
    language: 'fa',
    repoId: 'C1Tech/whisper_base_persian',
    fileName: 'model.safetensors',
    approxSizeMb: 277,
    supported: false,
    requiresConversion: true,
    noteFa: 'فرمت: safetensors — برای اجرا بعد از دانلود نیاز به تبدیل به GGML دارد '
        '(q5_1 حدود ۶۰–۷۰ مگابایت). whisper.cpp فقط GGML/GGUF را بارگذاری می‌کند.',
    tags: ['مناسب فارسی', 'پیشنهادی', 'نیاز به تبدیل'],
  ),
  CuratedPack(
    id: 'persian-accurate',
    titleFa: 'فارسی دقیق (Large v3 Turbo — نسخهٔ ۱.۵ گیگابایتی)',
    subtitleFa: 'مدل فاین‌تیون‌شدهٔ فارسی Givia (Whisper large-v3-turbo) — فایل GGML',
    badge: 'دقیق‌ترین',
    language: 'fa',
    repoId: 'givia/whisper-large-v3-turbo-persian',
    fileName: 'ggml-persian-v3-turbo.bin',
    approxSizeMb: 1549,
    noteFa: 'حدود ۱.۵ گیگابایت؛ به رم زیاد نیاز دارد (هشدار حافظه را جدی بگیرید).',
    tags: ['مناسب فارسی', 'آمادهٔ اجرا'],
  ),
  CuratedPack(
    id: 'persian-ultralight',
    titleFa: 'فارسی فوق‌سبک',
    subtitleFa: 'Whisper base چندزبانه Q5_1 — برای گوشی‌های کم‌رم و تست سریع',
    badge: 'کم‌حجم',
    language: 'fa',
    repoId: 'ggerganov/whisper.cpp',
    fileName: 'ggml-base-q5_1.bin',
    approxSizeMb: 57,
    noteFa: 'حدود ۶۰ مگابایت؛ دقت فارسی متوسط است اما بسیار سریع اجرا می‌شود.',
    tags: ['مناسب فارسی'],
  ),
  CuratedPack(
    id: 'english-fast',
    titleFa: 'انگلیسی سریع',
    subtitleFa: 'Whisper base.en Q5_1 — دیکتهٔ انگلیسی با سرعت بالا',
    badge: 'انگلیسی',
    language: 'en',
    repoId: 'ggerganov/whisper.cpp',
    fileName: 'ggml-base.en-q5_1.bin',
    approxSizeMb: 57,
    noteFa: 'حدود ۶۰ مگابایت؛ فقط انگلیسی (فارسی را پشتیبانی نمی‌کند).',
    tags: ['فقط انگلیسی'],
  ),
  CuratedPack(
    id: 'tiny-fast',
    titleFa: 'فوق‌سریع Tiny',
    subtitleFa: 'Whisper tiny Q5_1 — کم‌ترین مصرف رم (۳۲ مگابایت)',
    badge: 'Tiny',
    language: 'fa',
    repoId: 'ggerganov/whisper.cpp',
    fileName: 'ggml-tiny-q5_1.bin',
    approxSizeMb: 31,
    noteFa: 'دقت فارسی پایین است؛ برای تست سریع موتور مناسب است.',
    tags: ['مناسب فارسی'],
  ),
];
