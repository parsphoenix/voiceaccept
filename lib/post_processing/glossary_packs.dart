/// Built-in, toggleable technical term packs for Persian + English code-switching.
library;

class GlossaryPack {
  final String id;
  final String titleFa;
  final String emoji;
  final List<String> terms; // English terms kept in Latin script
  final Map<String, String> phonetic; // Persian phonetic transliteration -> Latin term

  const GlossaryPack({
    required this.id,
    required this.titleFa,
    required this.emoji,
    required this.terms,
    required this.phonetic,
  });

  int get entryCount => terms.length + phonetic.length;
}

const List<GlossaryPack> glossaryPacks = [
  GlossaryPack(
    id: 'software_devops',
    titleFa: 'نرم‌افزار و DevOps',
    emoji: '💻',
    terms: [
      'API', 'REST', 'GraphQL', 'gRPC', 'WebSocket', 'Docker', 'Kubernetes', 'CI/CD',
      'GitHub', 'GitLab', 'Git', 'Flutter', 'Dart', 'React', 'Next.js', 'Node.js',
      'TypeScript', 'JavaScript', 'Python', 'Java', 'Kotlin', 'Swift', 'PostgreSQL',
      'MySQL', 'MongoDB', 'Redis', 'SQLite', 'Linux', 'Nginx', 'server', 'deploy',
      'backend', 'frontend', 'database', 'container', 'microservice', 'repository',
      'commit', 'pull request', 'merge', 'branch', 'pipeline', 'debug', 'refactor',
      'JSON', 'YAML', 'HTTP', 'HTTPS', 'SSH', 'CLI', 'SDK', 'NDK', 'Gradle', 'APK',
      // v1.5.0: modest expansion of everyday engineering terms
      'Webhook', 'endpoint', 'middleware', 'cache', 'queue', 'proxy', 'localhost',
      'firewall', 'DNS', 'SSL', 'TLS', 'OAuth', 'JWT', 'token', 'regex', 'log',
      'monitoring', 'dashboard', 'request', 'response', 'client', 'service',
      'Terraform', 'Ansible', 'Docker Compose', 'CI', 'CD', 'Jira', 'Slack',
    ],
    phonetic: {
      'گیت هاب': 'GitHub', 'گیت‌هاب': 'GitHub', 'گیت لب': 'GitLab', 'گیت لب ': 'GitLab',
      'فلاتر': 'Flutter', 'داکر': 'Docker', 'کوبرنتیز': 'Kubernetes', 'کوبر نتیز': 'Kubernetes',
      'ای پی آی': 'API', 'ایی پی آی': 'API', 'ای‌پی‌آی': 'API',
      'رست ای پی آی': 'REST API', 'گراف کیو ال': 'GraphQL', 'وب سوکت': 'WebSocket',
      'ریدیس': 'Redis', 'پستگرس': 'PostgreSQL', 'پستگرس کیو ال': 'PostgreSQL',
      'مای اس کیو ال': 'MySQL', 'مانگو دی بی': 'MongoDB', 'جی سون': 'JSON',
      'اس کیو ال': 'SQL', 'اس‌کیو‌ال': 'SQL', 'اچ تی تی پی': 'HTTP',
      'ری اکت': 'React', 'نکست جی اس': 'Next.js', 'نود جی اس': 'Node.js',
      'پایتون': 'Python', 'جاوا اسکریپت': 'JavaScript', 'تایپ اسکریپت': 'TypeScript',
      'کاتلین': 'Kotlin', 'لینوکس': 'Linux', 'انجینکس': 'Nginx', 'انگینکس': 'Nginx',
      'دیپلوی': 'deploy', 'بک اند': 'backend', 'فرانت اند': 'frontend',
      'دیتابیس': 'database', 'دیتا بیس': 'database', 'کانتینر': 'container',
      'میکروسرویس': 'microservice', 'ریپازیتوری': 'repository', 'رپازیتوری': 'repository',
      'کامیت': 'commit', 'پول ریکوئست': 'pull request', 'مرج': 'merge', 'برنچ': 'branch',
      'دیباگ': 'debug', 'ریفکتور': 'refactor', 'سرور': 'server', 'کلود': 'cloud',
      'ایمیج': 'image', 'وردپرس': 'WordPress', 'دیجی‌کالا': 'Digikala',
      // v1.5.0 additions
      'وب هوک': 'Webhook', 'اند پوینت': 'endpoint', 'میدل ور': 'middleware',
      'کش': 'cache', 'کيو': 'queue', 'پراکسی': 'proxy', 'لوکال هاست': 'localhost',
      'فایروال': 'firewall', 'دی ان اس': 'DNS', 'او آث': 'OAuth', 'توکن': 'token',
      'رجکس': 'regex', 'لاگ': 'log', 'مانیتورینگ': 'monitoring', 'داشبورد': 'dashboard',
      'ریکوئست': 'request', 'ریسپانس': 'response', 'کلیانت': 'client',
      'سرویس': 'service', 'ترافورم': 'Terraform', 'انسیبل': 'Ansible', 'جیرا': 'Jira',
      'اسلک': 'Slack',
    },
  ),
  GlossaryPack(
    id: 'ai_data_science',
    titleFa: 'هوش مصنوعی و علم داده',
    emoji: '🤖',
    terms: [
      'Machine Learning', 'Deep Learning', 'Neural Network', 'Transformer', 'LLM',
      'token', 'prompt', 'embedding', 'dataset', 'PyTorch', 'TensorFlow', 'Hugging Face',
      'fine-tune', 'inference', 'benchmark', 'quantization', 'GGUF', 'ONNX', 'Whisper',
      'attention', 'gradient', 'overfitting', 'epoch', 'batch size', 'vector database',
      'RAG', 'agent', 'reinforcement learning', 'diffusion model', 'GPU', 'CUDA',
    ],
    phonetic: {
      'ماشین لرنینگ': 'Machine Learning', 'دیپ لرنینگ': 'Deep Learning',
      'نورال نتورک': 'Neural Network', 'ترنسفورمر': 'Transformer', 'ترنسفورمرز': 'Transformers',
      'توکن': 'token', 'توکن‌ها': 'tokens', 'پرامپت': 'prompt', 'امبدینگ': 'embedding',
      'دیتاست': 'dataset', 'پی تورچ': 'PyTorch', 'تنسورفلو': 'TensorFlow',
      'هاگینگ فیس': 'Hugging Face', 'فاین تیون': 'fine-tune', 'اینفرنس': 'inference',
      'بنچمارک': 'benchmark', 'کوانتیزیشن': 'quantization', 'ویسپر': 'Whisper',
      'ایجنت': 'agent', 'رگ': 'RAG', 'جی پی یو': 'GPU', 'ردیف': 'radif',
    },
  ),
  GlossaryPack(
    id: 'design_ui',
    titleFa: 'طراحی و رابط کاربری',
    emoji: '🎨',
    terms: [
      'Figma', 'UI', 'UX', 'Design System', 'responsive', 'grid', 'font', 'animation',
      'prototype', 'wireframe', 'component', 'layout', 'dark mode', 'icon', 'spacing',
      'typography', 'Material Design', 'RTL', 'LTR', 'accessibility', 'landing page',
    ],
    phonetic: {
      'فیگما': 'Figma', 'یو آی': 'UI', 'یو ایکس': 'UX', 'دیزاین سیستم': 'Design System',
      'ریسپانسیو': 'responsive', 'گرید': 'grid', 'فونت': 'font', 'انیمیشن': 'animation',
      'پروتوتایپ': 'prototype', 'وایرفریم': 'wireframe', 'کامپوننت': 'component',
      'کانپوننت': 'component', 'لی‌اوت': 'layout', 'لی اوت': 'layout',
      'دارک مود': 'dark mode', 'آیکون': 'icon', 'تایپوگرافی': 'typography',
      'متریال دیزاین': 'Material Design', 'اکسس‌بیلیتی': 'accessibility',
      'لندینگ': 'landing', 'لندینگ پیج': 'landing page',
    },
  ),
  GlossaryPack(
    id: 'medical',
    titleFa: 'پزشکی',
    emoji: '🩺',
    terms: [
      'MRI', 'CT Scan', 'ECG', 'EEG', 'ultrasound', 'biopsy', 'antibiotic', 'diagnosis',
      'prognosis', 'symptom', 'syndrome', 'chronic', 'acute', 'dosage', 'prescription',
      'blood pressure', 'heart rate', 'immune system', 'vaccine', 'surgery', 'anesthesia',
    ],
    phonetic: {
      'ام آر آی': 'MRI', 'سی تی اسکن': 'CT Scan', 'ای سی جی': 'ECG', 'ای ای جی': 'EEG',
      'سونوگرافی': 'ultrasound', 'بیوپسی': 'biopsy', 'آنتی بیوتیک': 'antibiotic',
      'تشخیص': 'diagnosis', 'پروگنوز': 'prognosis', 'سیمپتوم': 'symptom',
      'سندرم': 'syndrome', 'مزمن': 'chronic', 'حاد': 'acute', 'دوزاژ': 'dosage',
      'نسخه': 'prescription', 'فشار خون': 'blood pressure', 'ضربان قلب': 'heart rate',
      'سیستم ایمنی': 'immune system', 'واکسن': 'vaccine', 'جراحی': 'surgery',
      'بیهوشی': 'anesthesia',
    },
  ),
  GlossaryPack(
    id: 'finance_crypto',
    titleFa: 'مالی و کریپتو',
    emoji: '💰',
    terms: [
      'Bitcoin', 'Ethereum', 'blockchain', 'wallet', 'stablecoin', 'DeFi', 'NFT',
      'spot', 'futures', 'liquidity', 'market cap', 'portfolio', 'dividend', 'inflation',
      'interest rate', 'exchange', 'tokenomics', 'staking', 'cold wallet', 'ETF',
    ],
    phonetic: {
      'بیت کوین': 'Bitcoin', 'بیت‌کوین': 'Bitcoin', 'اتریوم': 'Ethereum',
      'بلاک چین': 'blockchain', 'بلاکچین': 'blockchain', 'کیف پول': 'wallet',
      'واله': 'wallet', 'ولت': 'wallet', 'استیبل کوین': 'stablecoin', 'دیفای': 'DeFi',
      'ان اف تی': 'NFT', 'اسپات': 'spot', 'فیوچرز': 'futures', 'لیکوییدیتی': 'liquidity',
      'مارکت کپ': 'market cap', 'پرتفوی': 'portfolio', 'سود سهام': 'dividend',
      'تورم': 'inflation', 'نرخ بهره': 'interest rate', 'صرافی': 'exchange',
      'استیکینگ': 'staking', 'کیف پول سرد': 'cold wallet',
    },
  ),
  GlossaryPack(
    id: 'gaming',
    titleFa: 'گیمینگ',
    emoji: '🎮',
    terms: [
      'gameplay', 'frame rate', 'FPS', 'patch', 'meta', 'skin', 'lobby', 'quest',
      'boss fight', 'achievement', 'respawn', 'campaign', 'multiplayer', 'co-op',
      'speedrun', 'hitbox', 'nerf', 'buff', 'matchmaking', 'loadout',
    ],
    phonetic: {
      'گیم پلی': 'gameplay', 'فریم ریت': 'frame rate', 'اف پی اس': 'FPS', 'پچ': 'patch',
      'متا': 'meta', 'اسکین': 'skin', 'لوبی': 'lobby', 'کوئست': 'quest',
      'باس فایت': 'boss fight', 'آچیومنت': 'achievement', 'ریسپاون': 'respawn',
      'کمپین': 'campaign', 'مولتی پلیر': 'multiplayer', 'کوآپ': 'co-op',
      'اسپیدران': 'speedrun', 'هیت باکس': 'hitbox', 'نرف': 'nerf', 'باف': 'buff',
      'مچ میکینگ': 'matchmaking', 'لوداوت': 'loadout',
    },
  ),
];

GlossaryPack? glossaryPackById(String id) {
  for (final p in glossaryPacks) {
    if (p.id == id) return p;
  }
  return null;
}

/// All terms (+ phonetic targets) from the enabled packs, deduplicated, for the
/// Whisper initial prompt.
List<String> activePackTerms(Iterable<String> enabledPackIds) {
  final seen = <String>{};
  final out = <String>[];
  for (final id in enabledPackIds) {
    final pack = glossaryPackById(id);
    if (pack == null) continue;
    for (final t in pack.terms) {
      if (seen.add(t.toLowerCase())) out.add(t);
    }
  }
  return out;
}

/// All phonetic rules from enabled packs as (spoken -> replacement).
Map<String, String> activePackPhonetics(Iterable<String> enabledPackIds) {
  final out = <String, String>{};
  for (final id in enabledPackIds) {
    final pack = glossaryPackById(id);
    if (pack == null) continue;
    out.addAll(pack.phonetic);
  }
  return out;
}
