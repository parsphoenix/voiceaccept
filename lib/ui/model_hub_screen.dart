import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../cloud/cloud_engine.dart';
import '../cloud/cloud_key_store.dart';
import '../cloud/cloud_models.dart';
import '../core/formatting.dart';
import '../core/theme.dart';
import '../hf_hub/curated_packs.dart';
import '../hf_hub/download_manager.dart';
import '../hf_hub/hf_api.dart';
import '../hf_hub/hf_url_parser.dart';
import '../hf_hub/model_grouping.dart';
import '../hf_hub/persian_support.dart';
import '../inference/gguf_probe.dart';
import '../inference/lombalo_bilingual.dart';
import '../inference/memory_guard.dart';
import '../inference/mixed_asr_pipeline.dart';
import '../inference/model_advisor.dart';
import '../inference/model_format_router.dart';
import '../inference/pytorch_resolver.dart';
import '../storage/models.dart';
import 'desktop_file_picker.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';
import 'widgets/waveform_view.dart';

class ModelHubScreen extends ConsumerStatefulWidget {
  const ModelHubScreen({super.key});

  @override
  ConsumerState<ModelHubScreen> createState() => _ModelHubScreenState();
}

class _ModelHubScreenState extends ConsumerState<ModelHubScreen> {
  final TextEditingController _queryController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();

  List<HfModelSummary> _results = const [];
  bool _searching = false;
  String _searchError = '';
  String? _language;
  String? _format;
  String _sort = 'downloads';
  bool _persianSupportOnly = false;
  bool _didInitialSearch = false;
  int _tab = 0; // 0 = پک‌ها, 1 = نصب‌شده‌ها, 2 = جست‌وجو, 3 = آنلاین

  // v2.2.1: dedicated Smart Mixed pair card state (fa.tzf + en-ru-uk.tzf).
  static const String _smartMixedRepoId = 'TelegramMessenger/TinyASR';
  bool _pairBusy = false;
  bool _pairAutoPending = false;

  InstalledModel? _pairJudge(List<InstalledModel> models) {
    for (final m in models) {
      if (MixedAsrCompanion.isJudgePackModel(m)) return m;
    }
    return null;
  }

  /// The companion found by the engine's own rule (en-ru-uk preferred, then
  /// en-fa / any other English TinyASR pack).
  InstalledModel? _pairCompanion(List<InstalledModel> models, InstalledModel? judge) {
    final exact = _pairCompanionExact(models);
    if (exact != null) return exact;
    return MixedAsrCompanion.findCompanion(models, judgeModelId: judge?.id);
  }

  /// The preferred English companion `en-ru-uk.tzf` specifically.
  InstalledModel? _pairCompanionExact(List<InstalledModel> models) {
    for (final m in models) {
      if (MixedAsrCompanion.packFileName(m.path) == MixedAsrCompanion.preferredCompanionFileName) return m;
    }
    return null;
  }

  bool _pairActive(List<InstalledModel> models, AppSettings settings) {
    final judge = _pairJudge(models);
    if (judge == null) return false;
    return settings.selectedModelId == judge.id &&
        settings.smartMixedEnabled &&
        _pairCompanion(models, judge) != null;
  }

  /// v2.2.1: activates both packs in one tap — selects the fa.tzf judge,
  /// enables Smart Mixed, turns Lombalo off if it was left on and switches to
  /// the auto mixed language mode.
  Future<bool> _activateSmartMixedPair() async {
    final models = ref.read(modelsProvider);
    final judge = _pairJudge(models);
    final companion = _pairCompanion(models, judge);
    if (judge == null || companion == null) return false;
    if (ref.read(dictationProvider).isListening) {
      if (mounted) showAppSnack(context, 'ابتدا ضبط فعلی را تمام کنید', error: true);
      return false;
    }
    await ref.read(modelsProvider.notifier).select(judge);
    await ref.read(settingsProvider.notifier).update((s) {
      var next = s;
      if (next.lombaloBilingualEnabled) next = LombaloBilingual.disable(next);
      return next.copyWith(
        selectedModelId: judge.id,
        smartMixedEnabled: true,
        languageMode: 'codeSwitch',
      );
    });
    await ref.read(modelsProvider.notifier).load();
    if (mounted) {
      showAppSnack(context, 'دوزبانهٔ هوشمند فعال شد: ‎fa.tzf + ${companion.displayName}');
    }
    return true;
  }

  /// v2.2.1: one-tap download of whichever of the two pair packs is missing;
  /// once both are installed the pair is activated automatically.
  Future<void> _downloadSmartMixedPair() async {
    if (_pairBusy) return;
    final models = ref.read(modelsProvider);
    final judge = _pairJudge(models);
    final companionExact = _pairCompanionExact(models);
    if (judge != null && companionExact != null) {
      await _activateSmartMixedPair();
      return;
    }
    setState(() => _pairBusy = true);
    try {
      final bundles = await _client.fetchBundles(_smartMixedRepoId);
      ModelBundle? findBundle(String fileName) {
        for (final b in bundles) {
          if (p.basename(b.primaryFile) == fileName) return b;
          if (b.files.any((f) => p.basename(f.path) == fileName)) return b;
        }
        return null;
      }

      final wanted = <ModelBundle>[];
      if (judge == null) {
        final b = findBundle('fa.tzf.gz');
        if (b == null) throw Exception('فایل fa.tzf.gz در مخزن پیدا نشد');
        wanted.add(b);
      }
      if (companionExact == null) {
        final b = findBundle('en-ru-uk.tzf.gz');
        if (b == null) throw Exception('فایل en-ru-uk.tzf.gz در مخزن پیدا نشد');
        wanted.add(b);
      }
      if (wanted.isEmpty) return;
      final notifier = ref.read(downloadsProvider.notifier);
      for (final b in wanted) {
        await notifier.enqueue(repoId: _smartMixedRepoId, bundle: b, revision: 'main');
      }
      _pairAutoPending = true;
      if (mounted) {
        showAppSnack(context, 'دانلود جفت دوزبانهٔ هوشمند آغاز شد — پس از پایان هر دو، خودکار فعال می‌شود');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'دانلود جفت دوزبانه ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _pairBusy = false);
    }
  }

  /// Called from build: activates the pair as soon as both downloads finished.
  void _maybeAutoActivatePair(List<InstalledModel> models, List<DownloadTask> downloads) {
    if (!_pairAutoPending) return;
    final judge = _pairJudge(models);
    final companion = _pairCompanionExact(models);
    if (judge != null && companion != null) {
      _pairAutoPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_activateSmartMixedPair());
      });
      return;
    }
    final pairTasks = downloads.where((t) =>
        t.repoId == _smartMixedRepoId &&
        (t.bundle.primaryFile.endsWith('fa.tzf.gz') || t.bundle.primaryFile.endsWith('en-ru-uk.tzf.gz')));
    final anyActive = pairTasks.any((t) => !t.isTerminal);
    if (pairTasks.isNotEmpty && !anyActive) {
      final failed = pairTasks.any((t) => t.state == DownloadState.failed);
      _pairAutoPending = false;
      if (failed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showAppSnack(context, 'دانلود یکی از پک‌های جفت کامل نشد؛ دوباره تلاش کنید', error: true);
        });
      }
    }
  }

  void _selectTab(int i) {
    if (i == _tab) return;
    setState(() => _tab = i);
    if (i == 2 && !_didInitialSearch) {
      _didInitialSearch = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _runSearch());
    }
  }

  HfClient get _client {
    final s = ref.read(settingsProvider);
    return ref.read(hfClientProvider)
      ..endpoint = s.hfEndpoint
      ..token = s.hfToken
      ..proxyUrl = s.proxyUrl;
  }

  @override
  void dispose() {
    _queryController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    if (_searching) return;
    setState(() {
      _searching = true;
      _searchError = '';
    });
    try {
      final list = await _client.searchModels(
        query: _queryController.text,
        language: _language,
        format: _format,
        sort: _sort,
        limit: 24,
      );
      if (mounted) setState(() => _results = list);
    } catch (e) {
      if (mounted) setState(() => _searchError = e.toString());
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _handlePastedInput() async {
    final raw = _urlController.text.trim();
    if (raw.isEmpty) {
      showAppSnack(context, 'لینک یا شناسهٔ مخزن را وارد کنید', error: true);
      return;
    }
    final settings = ref.read(settingsProvider);
    final parsed = HfUrlParser.parse(raw, endpoint: settings.hfEndpoint);
    if (parsed == null) {
      showAppSnack(context, 'ورودی شناسایی نشد. نمونه: owner/repo یا https://huggingface.co/owner/repo', error: true);
      return;
    }
    if (parsed.repoId != null) {
      await _openRepo(parsed.repoId!, filterFile: parsed.filePath);
    } else {
      showAppSnack(context,
          'این لینک مستقیم خارج از هاگینگ فیس است. لینک مخزن یا فایل هاگینگ فیس (huggingface.co/…) وارد کنید.',
          error: true);
    }
  }

  Future<void> _openRepo(String repoId, {String? filterFile}) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _RepoBundlesSheet(repoId: repoId, filterFile: filterFile, onDownload: _confirmAndDownload),
    );
  }

  Future<void> _confirmAndDownload(String repoId, ModelBundle bundle, {bool forceRaw = false}) async {
    if (bundle.requiresConversion && !forceRaw) {
      await _showConversionDialog(repoId, bundle);
      return;
    }
    final status = ref.read(deviceStatusProvider);
    if (status.availableRamMb > 0 && bundle.supported) {
      final verdict = MemoryGuard.evaluate(
          modelSizeBytes: bundle.totalSizeBytes, availableRamMb: status.availableRamMb);
      if (verdict.shouldWarn) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(verdict.level == MemoryWarningLevel.danger ? 'حافظه کافی نیست' : 'هشدار حافظه'),
            content: Text(verdict.messageFa),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('با این حال ادامه')),
            ],
          ),
        );
        if (proceed != true) return;
      }
    }
    final task = await ref
        .read(downloadsProvider.notifier)
        .enqueue(repoId: repoId, bundle: bundle, revision: 'main');
    if (!mounted) return;
    showAppSnack(context,
        'دانلود «${bundle.title}» آغاز شد${task == null ? '' : ' — پیشرفت را در بالای مرکز مدل ببینید'}');
  }

  Future<void> _showConversionDialog(String repoId, ModelBundle bundle) async {
    final resolver = PyTorchResolver(_client);
    await showDialog<void>(
      context: context,
      builder: (ctx) => FutureBuilder<PyTorchFallbackResult>(
        future: resolver.resolve(repoId),
        builder: (ctx, snap) {
          final result = snap.data;
          return AlertDialog(
            title: const Text('وزن PyTorch/safetensors — نیاز به تبدیل'),
            content: SizedBox(
              width: double.maxFinite,
              child: snap.connectionState != ConnectionState.done
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(result?.messageFa ??
                              '${bundle.formatInfo.noteFa}\nwhisper.cpp فقط GGML/GGUF را بارگذاری می‌کند؛ این فایل بعد از دانلود باید به GGML تبدیل شود.'),
                          const SizedBox(height: 12),
                          if (result != null && result.alternatives.isNotEmpty)
                            for (final alt in result.alternatives)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.swap_horiz_rounded),
                                title: Text(alt.id, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    '${alt.formats.join('/')} · ⬇ ${Fmt.persianDigits(alt.downloads.toString())} · ♥ ${alt.likes}'),
                                onTap: () {
                                  Navigator.pop(ctx);
                                  _openRepo(alt.id);
                                },
                              ),
                        ],
                      ),
                    ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
              FilledButton.tonal(
                onPressed: () {
                  Navigator.pop(ctx);
                  _confirmAndDownload(repoId, bundle, forceRaw: true);
                },
                child: const Text('دانلود فایل خام (تبدیل دستی)'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _downloadCurated(CuratedPack pack, {CuratedVariant? variant}) async {
    final client = _client;
    if (!mounted) return;
    final fileName = variant?.fileName ?? pack.fileName;
    showAppSnack(context, 'در حال بررسی فایل‌های ${pack.repoId}…');
    try {
      final bundles = await client.fetchBundles(pack.repoId);
      ModelBundle? target;
      for (final b in bundles) {
        if (p.basename(b.primaryFile) == fileName) {
          target = b;
          break;
        }
      }
      if (target == null) {
        for (final b in bundles) {
          if (b.files.any((f) => p.basename(f.path) == fileName)) {
            target = b;
            break;
          }
        }
      }
      if (target == null) {
        if (mounted) {
          showAppSnack(context, 'فایل $fileName در مخزن ${pack.repoId} پیدا نشد', error: true);
        }
        return;
      }
      await _confirmAndDownload(pack.repoId, target);
    } catch (e) {
      if (mounted) showAppSnack(context, 'دریافت اطلاعات مخزن ناموفق بود: $e', error: true);
    }
  }

  Future<void> _benchmark(InstalledModel model) async {
    if (model.runtime == 'cloud') {
      showAppSnack(context, 'بنچمارک RTF فقط برای مدل‌های آفلاین معنی دارد؛ مدل ابری به شبکه وابسته است.');
      return;
    }
    showAppSnack(context, 'در حال اجرای بنچمارک ${model.displayName}…');
    try {
      final result = await ref.read(dictationProvider.notifier).benchmarkModel(model);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('نتیجهٔ بنچمارک RTF'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(model.displayName, style: Theme.of(ctx).textTheme.titleSmall),
              const SizedBox(height: 12),
              _kv('مدت آزمون صوتی', Fmt.duration(result.audioMs)),
              _kv('زمان پردازش', Fmt.duration(result.elapsedMs)),
              _kv('زمان بارگذاری', Fmt.duration(result.loadMs)),
              _kv('RTF', result.rtf.toStringAsFixed(3)),
              const SizedBox(height: 8),
              Text(ModelAdvisor.rtfLabel(result.rtf), style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(
                'RTF کمتر از ۱ یعنی سریع‌تر از زمان واقعی. آزمون روی بافر صوتی مصنوعی انجام شده؛ '
                'متن خروجی مهم نیست، زمان‌بندی واقعی موتور روی همین گوشی است.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('باشه'))],
        ),
      );
    } catch (e) {
      if (mounted) showAppSnack(context, 'بنچمارک ناموفق بود: $e', error: true);
    }
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Text('$k: ', style: const TextStyle(color: Colors.grey)),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );

  Future<void> _importLocalModel() async {
    final file = await pickFileForImport(context, ref, kind: 'model');
    if (!mounted || file == null) return;
    var info = ModelFormatRouter.detectFileName(file.name);
    // A .gguf without a telling file name: sniff the GGUF header so a TinyASR
    // GGUF (general.architecture = audiocpp / TinyASR) goes to audio.cpp.
    if (info.format == ModelFormat.gguf && !file.name.toLowerCase().contains('tinyasr')) {
      final family = await GgufProbe.readFamily(file.path);
      if (family == 'tinyasr') info = ModelFormatRouter.detectFileName(file.name, ggufFamily: family);
      if (!mounted) return;
    }
    if (info.format == ModelFormat.unknown || info.format == ModelFormat.archive) {
      showAppSnack(context,
          'فقط فایل‌های مدل GGML/GGUF/ONNX/TFLite و پک‌های TinyASR (‎.tzf.gz/‎.tzf/‎.gz) قابل افزودن هستند (${file.name})',
          error: true);
      return;
    }
    final status = ref.read(deviceStatusProvider);
    if (status.availableRamMb > 0 && info.supported) {
      final verdict = MemoryGuard.evaluate(
          modelSizeBytes: file.sizeBytes, availableRamMb: status.availableRamMb);
      if (verdict.shouldWarn) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('هشدار حافظه'),
            content: Text(verdict.messageFa),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('افزودن با این حال')),
            ],
          ),
        );
        if (proceed != true) return;
      }
    }
    final model = InstalledModel(
      id: 'local::${file.name}::${DateTime.now().millisecondsSinceEpoch}',
      displayName: file.name,
      path: file.path,
      format: info.formatKey,
      runtime: info.runtimeKey,
      sizeBytes: file.sizeBytes,
      quantization: ModelFormatRouter.extractQuantization(file.name),
      installedAtMs: DateTime.now().millisecondsSinceEpoch,
      supported: info.supported,
    );
    await ref.read(modelsProvider.notifier).upsert(model);
    if (mounted) {
      showAppSnack(
          context,
          info.supported
              ? 'مدل «${file.name}» نصب شد'
              : 'مدل ثبت شد اما به رانتایم ${info.runtimeKey} نیاز دارد که در این نسخه نیست');
    }
  }

  Future<void> _deleteModel(InstalledModel model) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف مدل'),
        content: Text('مدل «${model.displayName}» (${Fmt.bytes(model.sizeBytes)}) حذف شود؟ فایل از حافظه پاک می‌شود.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(modelsProvider.notifier).remove(model);
      if (mounted) showAppSnack(context, 'مدل حذف شد');
    }
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(downloadsProvider);
    final models = ref.watch(modelsProvider);
    final settings = ref.watch(settingsProvider);
    _maybeAutoActivatePair(models, downloads);
    final activeDownloads = downloads.where((t) => !t.isTerminal || t.state == DownloadState.failed).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('مرکز مدل'),
        actions: [
          RoundedIconButton(
            icon: 'reset',
            tooltip: 'بازخوانی مدل‌ها',
            box: 34,
            size: 17,
            onPressed: () => ref.read(modelsProvider.notifier).load(),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (activeDownloads.isNotEmpty) _DownloadQueueSection(tasks: activeDownloads),
            Padding(
              padding: const EdgeInsets.fromLTRB(BentoSpace.page, 2, BentoSpace.page, 6),
              child: AnimatedSegmentedControl<int>(
                values: const [0, 1, 2, 3],
                selected: _tab,
                labelOf: (v) => switch (v) {
                  0 => 'پک‌ها',
                  1 => 'نصب‌شده‌ها',
                  2 => 'جست‌وجو',
                  _ => 'آنلاین',
                },
                iconOf: (v) => switch (v) {
                  0 => 'sparkles',
                  1 => 'model',
                  2 => 'search',
                  _ => 'cloud',
                },
                onChanged: _selectTab,
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  _buildCuratedTab(),
                  _buildInstalledTab(models, settings),
                  _buildSearchTab(),
                  const _OnlineModelsTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchTab() {
    final scheme = Theme.of(context).colorScheme;
    final visibleResults = _persianSupportOnly
        ? _results
            .where((m) => PersianSupportDetector.forSummary(id: m.id, tags: m.tags, languages: m.languages).supportsPersian)
            .toList()
        : _results;
    return ListView(
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 110),
      children: [
        BentoCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('ورود لینک یا شناسهٔ مخزن',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 7),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        hintText: 'owner/repo یا https://huggingface.co/owner/repo',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _handlePastedInput(),
                    ),
                  ),
                  const SizedBox(width: 7),
                  FilledButton(onPressed: _handlePastedInput, child: const Text('بررسی')),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _queryController,
          decoration: InputDecoration(
            hintText: 'جست‌وجوی مدل گفتار به متن در هاگینگ فیس…',
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            suffixIcon: IconButton(
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              onPressed: _runSearch,
            ),
          ),
          onSubmitted: (_) => _runSearch(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _filterChip('همهٔ زبان‌ها', _language == null, () {
              _language = null;
              _runSearch();
            }),
            _filterChip('فارسی', _language == 'fa', () {
              _language = 'fa';
              _runSearch();
            }),
            _filterChip('انگلیسی', _language == 'en', () {
              _language = 'en';
              _runSearch();
            }),
            FilterChip(
              avatar: AppIcon('globe',
                  size: 14,
                  color: _persianSupportOnly ? AppTheme.accentTeal : scheme.onSurfaceVariant),
              label: const Text('فارسی‌پشتیبان', style: TextStyle(fontSize: 12)),
              selected: _persianSupportOnly,
              onSelected: (_) => setState(() => _persianSupportOnly = !_persianSupportOnly),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _filterChip('همهٔ فرمت‌ها', _format == null, () {
              _format = null;
              _runSearch();
            }),
            _filterChip('GGUF', _format == 'gguf', () {
              _format = 'gguf';
              _runSearch();
            }),
            _filterChip('ONNX', _format == 'onnx', () {
              _format = 'onnx';
              _runSearch();
            }),
            _filterChip('Vosk', _format == 'vosk', () {
              _format = 'vosk';
              _runSearch();
            }),
            _filterChip('TFLite', _format == 'tflite', () {
              _format = 'tflite';
              _runSearch();
            }),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _filterChip('پردانلودترین', _sort == 'downloads', () {
              _sort = 'downloads';
              _runSearch();
            }),
            _filterChip('محبوب‌ترین', _sort == 'likes', () {
              _sort = 'likes';
              _runSearch();
            }),
            _filterChip('تازه‌ترین', _sort == 'lastModified', () {
              _sort = 'lastModified';
              _runSearch();
            }),
          ],
        ),
        const SizedBox(height: 10),
        if (_searching) const LinearProgressIndicator(minHeight: 3),
        if (_searchError.isNotEmpty)
          BentoCard(
            child: Column(
              children: [
                Text(_searchError, style: TextStyle(color: scheme.error, fontSize: 12)),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: _runSearch, child: const Text('تلاش دوباره')),
              ],
            ),
          ),
        if (!_searching && _searchError.isEmpty && visibleResults.isEmpty)
          EmptyState(
            illustration: 'empty_search',
            title: 'نتیجه‌ای پیدا نشد',
            subtitle: 'عبارت دیگری را امتحان کنید یا فیلترها را بردارید.',
            action: TonalPillButton(label: 'تلاش دوباره', icon: 'reset', onPressed: _runSearch),
          ),
        for (final m in visibleResults) _buildSearchResultCard(m),
      ],
    );
  }

  Widget _buildSearchResultCard(HfModelSummary m) {
    final scheme = Theme.of(context).colorScheme;
    final pInfo = PersianSupportDetector.forSummary(id: m.id, tags: m.tags, languages: m.languages);
    return BentoCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(m.id,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr),
                    ),
                    const SizedBox(width: 6),
                    PersianBadge(pInfo, compact: true),
                  ],
                ),
                const SizedBox(height: 3),
                Text(pInfo.lineFa, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.5)),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    MiniTag('⬇ ${Fmt.persianDigits(_compact(m.downloads))}', AppAccent.sky),
                    MiniTag('♥ ${Fmt.persianDigits(m.likes.toString())}', AppAccent.peach),
                    for (final f in m.formats) MiniTag(f.toUpperCase(), AppAccent.sky),
                    for (final l in m.languages.take(2)) MiniTag(l.toUpperCase(), AppAccent.teal),
                    if (m.gated) MiniTag('محدود', AppAccent.amber, icon: 'lock'),
                  ],
                ),
              ],
            ),
          ),
          RoundedIconButton(
            icon: 'download',
            tooltip: 'مشاهدهٔ فایل‌ها و دانلود',
            color: scheme.primary,
            box: 34,
            size: 17,
            onPressed: () => _openRepo(m.id),
          ),
        ],
      ),
    );
  }

  String _compact(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) => FilterChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        onSelected: (_) => onTap(),
        visualDensity: VisualDensity.compact,
      );

  Widget _buildCuratedTab() {
    final scheme = Theme.of(context).colorScheme;
    final status = ref.watch(deviceStatusProvider);
    final rec = ModelAdvisor.recommend(totalRamMb: status.totalRamMb, cores: status.cores);
    final models = ref.watch(modelsProvider);
    final settings = ref.watch(settingsProvider);
    final downloads = ref.watch(downloadsProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 110),
      children: [
        // v2.2.1: dedicated Smart Mixed pair card — at the very top.
        _buildSmartMixedPairCard(models, settings, downloads),
        const SizedBox(height: 8),
        BentoCard(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 72, child: AppIllustration('model_hub', height: 62)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const AppIconInline('sparkles'),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text('پیشنهاد برای این گوشی',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(rec.reasonFa, style: TextStyle(fontSize: 11.3, color: scheme.onSurfaceVariant, height: 1.55)),
                    const SizedBox(height: 3),
                    Text(rec.modelHintFa,
                        style: TextStyle(fontSize: 10.5, color: scheme.primary, fontWeight: FontWeight.w700),
                        textDirection: TextDirection.ltr),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
          child: Text(
            'پک‌های پیشنهادی فقط فهرست می‌شوند و چیزی خودکار دانلود نمی‌شود؛ شما انتخاب می‌کنید. '
            'هر پک با موتور واقعی خودش اجرا می‌شود: Whisper (GGML/GGUF) با whisper.cpp، '
            'پک‌های TinyASR (‎.tzf.gz) با موتور بومی TinyASR و GGUF تینی‌ای‌اس‌آر با audio.cpp.',
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.2, height: 1.55),
          ),
        ),
        _curatedSectionHeader(
          title: 'TinyASR — فوق‌سریع، آفلاین کامل',
          subtitle: 'پیشنهاد اول: ‎fa.tzf (فارسی + انگلیسی ترکیبی) و همراه ‎en-ru-uk برای «دوزبانهٔ هوشمند»؛ '
              '۶۳M پارامتر، ۲۹–۳۷ مگابایت، نقطه‌گذاری و حروف بزرگ؛ موتور بومی Rust (‎.tzf.gz) و audio.cpp (‎.gguf)',
          color: AppAccent.teal,
        ),
        for (final pack in curatedPacks.where((p) => p.section == 'tinyasr')) _buildCuratedCard(pack),
        _curatedSectionHeader(
          title: 'Whisper — whisper.cpp',
          subtitle: 'پک‌های GGML/GGUF فارسی و انگلیسی (پردازش با whisper.cpp بومی)',
          color: AppAccent.violet,
        ),
        for (final pack in curatedPacks.where((p) => p.section != 'tinyasr')) _buildCuratedCard(pack),
      ],
    );
  }

  /// v2.2.1: the dedicated highlighted «جفت دوزبانهٔ هوشمند» card — both packs
  /// side by side (stacked on narrow screens), one-tap download of whichever
  /// is missing and one-tap activation («فعال‌سازی با هم»).
  Widget _buildSmartMixedPairCard(
      List<InstalledModel> models, AppSettings settings, List<DownloadTask> downloads) {
    final scheme = Theme.of(context).colorScheme;
    final judgePack = curatedPacks.firstWhere((p) => p.id == 'tinyasr-fa-tzf');
    final companionPack = curatedPacks.firstWhere((p) => p.id == 'tinyasr-en-ru-uk-tzf');
    final judge = _pairJudge(models);
    final companionExact = _pairCompanionExact(models);
    final active = _pairActive(models, settings);
    final bothInstalled = judge != null && companionExact != null;

    DownloadTask? taskFor(String fileName) {
      for (final t in downloads) {
        if (t.repoId != _smartMixedRepoId) continue;
        if (t.bundle.primaryFile.endsWith(fileName)) return t;
      }
      return null;
    }

    Widget packRow({
      required CuratedPack pack,
      required String roleFa,
      required bool installed,
      required DownloadTask? task,
      required String fileSuffix,
    }) {
      final downloading = task != null && !task.isTerminal;
      final pct = task == null || task.totalBytes <= 0 ? 0 : (task.progress * 100).round();
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
        ),
        child: Row(
          children: [
            AppIconInline(installed ? 'check' : 'download', color: installed ? AppAccent.teal : AppAccent.sky),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    pack.fileName,
                    textDirection: TextDirection.ltr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  Text(roleFa,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.3, color: scheme.onSurfaceVariant, height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            if (installed)
              const MiniTag('نصب است', AppAccent.teal, icon: 'check', strong: true)
            else if (downloading)
              MiniTag('${Fmt.persianDigits(pct.toString())}٪', AppAccent.sky)
            else ...[
              MiniTag('~${Fmt.persianDigits(pack.approxSizeMb.round().toString())} MB', AppAccent.sky),
              const SizedBox(width: 4),
              TonalPillButton(
                key: ValueKey('smart-mixed-row-download-$fileSuffix'),
                label: 'دریافت',
                icon: 'download',
                onPressed: () => _downloadCurated(pack),
              ),
            ],
          ],
        ),
      );
    }

    final judgeRow = packRow(
      pack: judgePack,
      roleFa: 'قاضی خط — فارسی + انگلیسی ترکیبی',
      installed: judge != null,
      task: taskFor('fa.tzf.gz'),
      fileSuffix: 'fa',
    );
    final companionRow = packRow(
      pack: companionPack,
      roleFa: 'گوش دوم انگلیسی — en + ru + uk',
      installed: companionExact != null,
      task: taskFor('en-ru-uk.tzf.gz'),
      fileSuffix: 'en',
    );

    return BentoCard(
      key: const ValueKey('smart-mixed-pair-card'),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AppIconInline('sparkles', color: AppAccent.teal),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'جفت دوزبانهٔ هوشمند: ‎fa.tzf + ‎en-ru-uk.tzf',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800, fontSize: 13.2),
                ),
              ),
              if (active)
                const MiniTag('هر دو فعال', AppAccent.teal, icon: 'check', strong: true)
              else
                const MiniTag('~۶۶ MB', AppAccent.sky, icon: 'download'),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'فارسی را فارسی و واژه‌های انگلیسی — حتی یک کلمهٔ انگلیسی وسط جملهٔ فارسی — را لاتین می‌نویسد. '
            'هر دو پک با یک لمس با هم دانلود و با هم فعال می‌شوند؛ ‎fa.tzf قاضی خط است و ‎en-ru-uk.tzf گوش دوم انگلیسی.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.55),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(builder: (context, c) {
            if (c.maxWidth >= 520) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: judgeRow),
                  const SizedBox(width: 8),
                  Expanded(child: companionRow),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [judgeRow, const SizedBox(height: 6), companionRow],
            );
          }),
          const SizedBox(height: 9),
          if (active)
            TonalPillButton(
              key: const ValueKey('smart-mixed-active-state'),
              label: 'هر دو فعال — دیکتهٔ فارسی + انگلیسی لاتین',
              icon: 'check',
              color: AppAccent.teal,
              expanded: true,
              onPressed: () => _activateSmartMixedPair(),
            )
          else
            FilledButton.icon(
              key: ValueKey(bothInstalled ? 'smart-mixed-activate-button' : 'smart-mixed-download-button'),
              onPressed: _pairBusy
                  ? null
                  : (bothInstalled ? () => _activateSmartMixedPair() : _downloadSmartMixedPair),
              icon: _pairBusy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download_rounded, size: 17),
              label: Text(
                bothInstalled
                    ? 'فعال‌سازی با هم (‎fa.tzf + ‎en-ru-uk)'
                    : 'دانلود هر دو با هم (~۶۶ MB)',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  Widget _curatedSectionHeader({
    required String title,
    required String subtitle,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 3.5, height: 14, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 7),
              Expanded(
                child: Text(title,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(subtitle,
                style: TextStyle(fontSize: 10.8, color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.5)),
          ),
        ],
      ),
    );
  }

  Widget _buildCuratedCard(CuratedPack pack) {
    final scheme = Theme.of(context).colorScheme;
    final pInfo = PersianSupportDetector.forName(pack.fileName, repoId: pack.repoId);
    return BentoCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(pack.titleFa,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, fontSize: 13.5)),
                    const SizedBox(height: 2),
                    Text(pack.subtitleFa, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11.5, height: 1.55)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              MiniTag(pack.badge, AppAccent.sky, strong: true),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              PersianBadge(pInfo, compact: true),
              for (final t in pack.tags) MiniTag(t, t.contains('تبدیل') ? AppAccent.amber : AppAccent.teal),
              if (pack.requiresConversion) const MiniTag('safetensors', AppAccent.amber, icon: 'warning'),
            ],
          ),
          const SizedBox(height: 6),
          Text(pack.repoId, style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant), textDirection: TextDirection.ltr),
          const SizedBox(height: 2),
          Text(pack.noteFa, style: TextStyle(fontSize: 11.2, color: scheme.onSurfaceVariant, height: 1.55)),
          const SizedBox(height: 8),
          if (pack.variants.isNotEmpty)
            Column(
              children: [
                for (final v in pack.variants)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(v.labelFa, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 11.8)),
                              Text(v.fileName,
                                  style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                                  textDirection: TextDirection.ltr,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                        MiniTag('~${Fmt.persianDigits(v.approxSizeMb.round().toString())} MB', AppAccent.sky),
                        const SizedBox(width: 5),
                        TonalPillButton(
                          label: 'دریافت',
                          icon: 'download',
                          onPressed: () => _downloadCurated(pack, variant: v),
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      MiniTag('~${Fmt.persianDigits(pack.approxSizeMb.round().toString())} MB', AppAccent.sky, icon: 'download'),
                      if (pack.language == 'fa') const MiniTag('فارسی', AppAccent.teal),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                TonalPillButton(
                  label: pack.requiresConversion ? 'دریافت (نیاز به تبدیل)' : 'دریافت',
                  icon: 'download',
                  color: pack.requiresConversion ? AppAccent.amber : null,
                  onPressed: () => _downloadCurated(pack),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildInstalledTab(List<InstalledModel> models, AppSettings settings) {
    final scheme = Theme.of(context).colorScheme;
    final status = ref.watch(deviceStatusProvider);
    if (models.isEmpty) {
      return EmptyState(
        illustration: 'model_hub',
        title: 'هنوز مدلی نصب نشده است',
        subtitle: 'از تب «پک‌ها» یک مدل پیشنهادی را دانلود کنید یا از تب جست‌وجو مدل GGML/GGUF دلخواه را پیدا کنید.',
        action: TonalPillButton(
          label: 'افزودن فایل مدل از حافظهٔ گوشی',
          icon: 'download',
          onPressed: _importLocalModel,
        ),
      );
    }
    final rec = ModelAdvisor.recommend(totalRamMb: status.totalRamMb, cores: status.cores);
    return ListView(
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 110),
      children: [
        BentoCard(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              const AppIconInline('bolt', color: AppAccent.amber),
              const SizedBox(width: 8),
              Expanded(
                child: Text(rec.reasonFa, style: TextStyle(fontSize: 11.3, color: scheme.onSurfaceVariant, height: 1.55)),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 6),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: TonalPillButton(
              label: 'افزودن فایل مدل از حافظهٔ گوشی',
              icon: 'download',
              onPressed: _importLocalModel,
            ),
          ),
        ),
        for (final m in models) _buildInstalledCard(m, settings),
      ],
    );
  }

  Widget _buildInstalledCard(InstalledModel m, AppSettings settings) {
    final scheme = Theme.of(context).colorScheme;
    final pInfo = PersianSupportDetector.forName(m.displayName, repoId: m.sourceRepo);
    final isSelected = m.id == settings.selectedModelId;
    return BentoCard(
      padding: const EdgeInsets.all(11),
      borderColor: isSelected ? scheme.primary.withValues(alpha: 0.45) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: (isSelected ? scheme.primary : AppAccent.sky).withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: AppIcon('model', size: 19, color: isSelected ? scheme.primary : AppAccent.sky),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.displayName,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.8),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        PersianBadge(pInfo, compact: true),
                        MiniTag(m.format.toUpperCase(), AppAccent.sky),
                        if (m.quantization != null) MiniTag(m.quantization!, AppAccent.teal),
                        MiniTag(Fmt.bytes(m.sizeBytes), AppAccent.green),
                        if (m.lastRtf != null)
                          MiniTag(ModelAdvisor.speedBadge(m.lastRtf!), AppAccent.amber, icon: 'bolt'),
                        if (!m.supported) const MiniTag('رانتایم ناموجود', AppAccent.red),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: isSelected
                      ? const MiniTag('مدل فعال', AppAccent.green, icon: 'check', strong: true)
                      : TonalPillButton(
                          label: 'انتخاب برای دیکته',
                          icon: 'check',
                          onPressed: () async {
                            await ref.read(modelsProvider.notifier).select(m);
                            if (mounted) {
                              showAppSnack(
                                  context,
                                  'مدل «${m.displayName}» انتخاب شد${m.lastRtf == null && m.runtime != 'cloud' ? ' — بنچمارک سریع اجرا می‌شود…' : ''}');
                            }
                          },
                        ),
                ),
              ),
              const SizedBox(width: 5),
              RoundedIconButton(icon: 'bolt', tooltip: 'بنچمارک RTF', onPressed: () => _benchmark(m)),
              const SizedBox(width: 5),
              RoundedIconButton(
                icon: 'trash',
                tooltip: 'حذف',
                color: scheme.error,
                onPressed: () => _deleteModel(m),
              ),
            ],
          ),
          if (m.lastRtf != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(ModelAdvisor.rtfLabel(m.lastRtf!),
                  style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant)),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Repo bundle picker sheet
// ---------------------------------------------------------------------------

class _RepoBundlesSheet extends ConsumerStatefulWidget {
  final String repoId;
  final String? filterFile;
  final Future<void> Function(String repoId, ModelBundle bundle) onDownload;

  const _RepoBundlesSheet({required this.repoId, this.filterFile, required this.onDownload});

  @override
  ConsumerState<_RepoBundlesSheet> createState() => _RepoBundlesSheetState();
}

class _RepoBundlesSheetState extends ConsumerState<_RepoBundlesSheet> {
  List<ModelBundle>? _bundles;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = ref.read(settingsProvider);
      final client = ref.read(hfClientProvider)
        ..endpoint = s.hfEndpoint
        ..token = s.hfToken
        ..proxyUrl = s.proxyUrl;
      final bundles = await client.fetchBundles(widget.repoId);
      if (!mounted) return;
      setState(() {
        _bundles = bundles;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pInfo = PersianSupportDetector.forName(widget.repoId);
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.repoId,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                      textDirection: TextDirection.ltr),
                ),
                PersianBadge(pInfo, compact: true),
              ],
            ),
            const SizedBox(height: 4),
            if (widget.filterFile != null)
              Text('فایل انتخاب‌شده: ${widget.filterFile}',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant), textDirection: TextDirection.ltr),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.cloud_off_rounded, size: 48, color: scheme.error),
                            const SizedBox(height: 10),
                            Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: scheme.error)),
                            const SizedBox(height: 12),
                            OutlinedButton(onPressed: _load, child: const Text('تلاش دوباره')),
                          ],
                        )
                      : _buildList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    final scheme = Theme.of(context).colorScheme;
    var bundles = _bundles ?? const <ModelBundle>[];
    final filter = widget.filterFile;
    if (filter != null && filter.isNotEmpty) {
      final base = p.basename(filter);
      final filtered = bundles.where((b) => b.files.any((f) => f.path == filter || p.basename(f.path) == base)).toList();
      if (filtered.isNotEmpty) bundles = filtered;
    }
    if (bundles.isEmpty) {
      return Center(
        child: Text('فایل مدل قابل دانلودی در این مخزن پیدا نشد.', style: TextStyle(color: scheme.onSurfaceVariant)),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 8),
      children: [
        for (final b in bundles)
          BentoCard(
            padding: const EdgeInsets.all(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(b.title,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr),
                    ),
                    const SizedBox(width: 6),
                    PersianBadge(PersianSupportDetector.forName(b.primaryFile), compact: true),
                    const SizedBox(width: 4),
                    MiniTag(
                      b.supported ? b.formatInfo.titleFa : 'نیاز به رانتایم/تبدیل',
                      b.supported ? AppAccent.green : AppAccent.amber,
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  children: [
                    if (b.quantization != null) MiniTag(b.quantization!, AppAccent.teal),
                    MiniTag(Fmt.bytes(b.totalSizeBytes), AppAccent.sky),
                    MiniTag('${b.fileCount} فایل', AppAccent.amber),
                  ],
                ),
                const SizedBox(height: 5),
                Text(b.formatInfo.noteFa, style: TextStyle(fontSize: 11.2, color: scheme.onSurfaceVariant, height: 1.55)),
                if (b.fileCount > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      b.files.take(6).map((f) => f.path.split('/').last).join(' · '),
                      style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant),
                      textDirection: TextDirection.ltr,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TonalPillButton(
                    label: b.requiresConversion ? 'نیاز به تبدیل' : 'دانلود',
                    icon: b.requiresConversion ? 'sparkles' : 'download',
                    color: b.requiresConversion ? AppAccent.amber : null,
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onDownload(widget.repoId, b);
                    },
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Download queue section (ONE card per download id)
// ---------------------------------------------------------------------------

class _DownloadQueueSection extends StatelessWidget {
  final List<DownloadTask> tasks;

  const _DownloadQueueSection({required this.tasks});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(maxHeight: 300),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(BentoSpace.page, 4, BentoSpace.page, 6),
        itemCount: tasks.length,
        itemBuilder: (context, index) {
          final t = tasks[index];
          return _DownloadTaskCard(key: ValueKey('dl-${t.id}'), task: t);
        },
      ),
    );
  }
}

class _DownloadTaskCard extends ConsumerWidget {
  final DownloadTask task;

  const _DownloadTaskCard({super.key, required this.task});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(downloadsProvider.notifier);
    final stateLabel = switch (task.state) {
      DownloadState.queued => 'در صف',
      DownloadState.downloading => 'در حال دانلود',
      DownloadState.paused => 'متوقف',
      DownloadState.verifying => 'بررسی یکپارچگی',
      DownloadState.completed => 'تکمیل شد',
      DownloadState.failed => 'خطا',
      DownloadState.canceled => 'لغو شد',
    };
    final progress = task.state == DownloadState.completed ? 1.0 : task.progress;
    return BentoCard(
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: AppIcon('download', size: 16, color: scheme.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.3),
                        textDirection: TextDirection.ltr),
                    Text(task.repoId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                        textDirection: TextDirection.ltr),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              MiniTag(
                task.state == DownloadState.completed ? '✓ $stateLabel' : stateLabel,
                task.state == DownloadState.failed
                    ? AppAccent.red
                    : task.state == DownloadState.completed
                        ? AppAccent.green
                        : AppAccent.sky,
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              color: task.state == DownloadState.failed ? scheme.error : scheme.primary,
              backgroundColor: scheme.primary.withValues(alpha: 0.12),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: Text(
                  task.state == DownloadState.failed && task.error != null
                      ? task.error!
                      : '${Fmt.percent(progress)} · ${Fmt.bytes(task.receivedBytes)} / ${Fmt.bytes(task.totalBytes)}'
                          '${task.speedBps > 0 ? ' · ${Fmt.speed(task.speedBps)}' : ''}'
                          '${task.etaSeconds != null && task.speedBps > 0 ? ' · ${Fmt.eta(task.etaSeconds!)}' : ''}',
                  style: TextStyle(
                      fontSize: 10.8, color: task.state == DownloadState.failed ? scheme.error : scheme.onSurfaceVariant),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
                if (task.state == DownloadState.downloading || task.state == DownloadState.verifying)
                  RoundedIconButton(
                    icon: 'pause',
                    tooltip: 'توقف موقت',
                    onPressed: () => notifier.pause(task.id),
                  ),
                if (task.state == DownloadState.paused || task.state == DownloadState.failed)
                  RoundedIconButton(
                    icon: 'play',
                    tooltip: 'ادامه',
                    onPressed: () {
                      if (task.state == DownloadState.failed) {
                        notifier.dismiss(task.id);
                        notifier.enqueue(repoId: task.repoId, bundle: task.bundle, revision: task.revision);
                      } else {
                        notifier.resume(task.id);
                      }
                    },
                  ),
                if (task.state != DownloadState.completed)
                  RoundedIconButton(
                    icon: 'stop',
                    tooltip: 'لغو و حذف',
                    color: scheme.error,
                    onPressed: () => notifier.cancel(task.id),
                  ),
                if (task.state == DownloadState.completed)
                  RoundedIconButton(
                    icon: 'check',
                    tooltip: 'بستن',
                    color: AppAccent.green,
                    onPressed: () => notifier.dismiss(task.id),
                  ),
              ],
            ),
            if (task.bundle.fileCount > 1)
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 4),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  title: Text('${task.filesDone} از ${task.bundle.fileCount} فایل',
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                  children: [
                    for (final f in task.filesProgress)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            AppIcon(f.done ? 'check' : 'file_audio',
                                size: 13, color: f.done ? AppAccent.green : scheme.onSurfaceVariant),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(f.path.split('/').last,
                                  style: const TextStyle(fontSize: 11),
                                  textDirection: TextDirection.ltr,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ),
                            Text(
                              '${Fmt.bytes(f.receivedBytes)} / ${Fmt.bytes(f.totalBytes)}',
                              style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                              textDirection: TextDirection.ltr,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (task.currentFile != null && task.state == DownloadState.downloading)
              Text(task.currentFile!.split('/').last,
                  style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Online / cloud providers tab (v1.4.0)
// ---------------------------------------------------------------------------

class _OnlineModelsTab extends ConsumerStatefulWidget {
  const _OnlineModelsTab();

  @override
  ConsumerState<_OnlineModelsTab> createState() => _OnlineModelsTabState();
}

class _OnlineModelsTabState extends ConsumerState<_OnlineModelsTab> {
  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _baseCtrl = TextEditingController();
  final TextEditingController _modelCtrl = TextEditingController();
  final TextEditingController _chatModelCtrl = TextEditingController();
  late String _providerId;
  late String _chatProviderId;
  bool _initialized = false;
  bool _fetching = false;
  bool _savingKey = false;
  String _error = '';
  List<CloudModel> _models = const [];

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _providerId = settings.cloudProviderId.trim().isEmpty ? 'openai' : settings.cloudProviderId.trim();
    _chatProviderId = settings.cloudChatProviderId.trim();
    _modelCtrl.text = settings.cloudModel;
    _chatModelCtrl.text = settings.cloudChatModel;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final settings = ref.read(settingsProvider);
    final info = CloudProviderInfo.byId(_providerId);
    _baseCtrl.text = settings.cloudBaseUrl.trim().isEmpty && info.id == 'custom'
        ? ''
        : (info.id == 'custom' ? settings.cloudBaseUrl : info.defaultBaseUrl);
    if (_chatProviderId.isEmpty) {
      _chatProviderId = CloudProviderInfo.chatProviderFor(_providerId)?.id ?? 'openai';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadKey(_providerId));
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _baseCtrl.dispose();
    _modelCtrl.dispose();
    _chatModelCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadKey(String providerId) async {
    final key = await ref.read(cloudKeyStoreProvider).read(cloudKeyName(providerId)) ?? '';
    if (!mounted) return;
    _keyCtrl.text = key;
  }

  void _switchProvider(String id) {
    if (id == _providerId) return;
    final info = CloudProviderInfo.byId(id);
    setState(() {
      _providerId = id;
      _error = '';
      _models = const [];
      if (info.id == 'custom') {
        _baseCtrl.text = ref.read(settingsProvider).cloudBaseUrl;
      } else {
        _baseCtrl.text = info.defaultBaseUrl;
      }
      if (CloudProviderInfo.chatProviderFor(id) != null) {
        _chatProviderId = id;
        final settings = ref.read(settingsProvider);
        if (settings.cloudChatModel.trim().isEmpty) {
          _chatModelCtrl.text = info.defaultChatModel;
        }
      }
    });
    _loadKey(id);
  }

  Future<void> _saveKey() async {
    if (_savingKey) return;
    setState(() => _savingKey = true);
    try {
      final key = _keyCtrl.text.trim();
      final store = ref.read(cloudKeyStoreProvider);
      if (key.isEmpty) {
        await store.delete(cloudKeyName(_providerId));
      } else {
        await store.write(cloudKeyName(_providerId), key);
      }
      final info = CloudProviderInfo.byId(_providerId);
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(
            cloudProviderId: _providerId,
            cloudBaseUrl: info.id == 'custom' ? _baseCtrl.text.trim() : s.cloudBaseUrl,
          ));
      final isAndroid = ref.read(platformSupportProvider).isAndroid;
      if (mounted) {
        showAppSnack(
            context,
            key.isEmpty
                ? 'کلید حذف شد'
                : isAndroid
                    ? 'کلید با Keystore رمزنگاری و ذخیره شد'
                    : 'کلید در فایل محلی با دسترسی محدود ‎(600) ذخیره شد');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'ذخیرهٔ کلید ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _savingKey = false);
    }
  }

  Future<void> _fetchModels() async {
    if (_fetching) return;
    setState(() {
      _fetching = true;
      _error = '';
      _models = const [];
    });
    try {
      await _saveKey();
      final info = CloudProviderInfo.byId(_providerId);
      final cfg = CloudConfig(
        providerId: _providerId,
        apiKey: _keyCtrl.text.trim(),
        baseUrl: info.id == 'custom' ? _baseCtrl.text.trim() : info.defaultBaseUrl,
        model: _modelCtrl.text.trim(),
      );
      final list = await ref.read(cloudServiceProvider).fetchModels(cfg);
      if (!mounted) return;
      setState(() {
        _models = list;
        if (list.isEmpty) {
          _error = info.id == 'custom'
              ? 'فهرست مدل‌ها از سرور سفارشی برنگشت؛ نام مدل را دستی وارد و انتخاب کنید.'
              : 'مدل گفتار‌به‌متنی در فهرست این حساب پیدا نشد.';
        }
      });
    } on CloudException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.detail == null || e.detail!.isEmpty ? e.message : '${e.message} — ${e.detail}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'دریافت فهرست مدل‌ها ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _selectCloudModel(String model) async {
    final m = model.trim();
    if (m.isEmpty) {
      showAppSnack(context, 'نام مدل را وارد کنید', error: true);
      return;
    }
    try {
      final key = _keyCtrl.text.trim();
      final store = ref.read(cloudKeyStoreProvider);
      if (key.isNotEmpty) await store.write(cloudKeyName(_providerId), key);
      final info = CloudProviderInfo.byId(_providerId);
      final chatModel = _chatModelCtrl.text.trim().isNotEmpty
          ? _chatModelCtrl.text.trim()
          : info.defaultChatModel;
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(
            cloudProviderId: _providerId,
            cloudModel: m,
            cloudBaseUrl: info.id == 'custom' ? _baseCtrl.text.trim() : s.cloudBaseUrl,
            cloudChatProviderId: _chatProviderId,
            cloudChatModel: chatModel,
          ));
      final row = InstalledModel(
        id: CloudConfig.modelRowIdFor(_providerId, m),
        displayName: '${info.labelFa} · $m',
        path: 'cloud://$_providerId/$m',
        format: 'cloud',
        runtime: 'cloud',
        sizeBytes: 0,
        quantization: 'ابر',
        language: null,
        sourceRepo: 'cloud',
        installedAtMs: DateTime.now().millisecondsSinceEpoch,
        selected: false,
        supported: true,
      );
      await ref.read(modelsProvider.notifier).upsert(row);
      await ref.read(modelsProvider.notifier).select(row);
      if (mounted) {
        showAppSnack(context, 'مدل ابری «${info.labelFa} · $m» برای دیکته فعال شد');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'انتخاب مدل ابری ناموفق بود: $e', error: true);
    }
  }

  Future<void> _saveChatSettings() async {
    final info = CloudProviderInfo.byId(_chatProviderId);
    final model = _chatModelCtrl.text.trim().isNotEmpty ? _chatModelCtrl.text.trim() : info.defaultChatModel;
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(
          cloudChatProviderId: _chatProviderId,
          cloudChatModel: model,
        ));
    if (mounted) showAppSnack(context, 'تنظیمات خلاصه/ترجمه ذخیره شد');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = ref.watch(settingsProvider);
    final models = ref.watch(modelsProvider);
    final info = CloudProviderInfo.byId(_providerId);
    final currentCloudRowId = settings.cloudModel.trim().isEmpty
        ? ''
        : CloudConfig.modelRowIdFor(_providerId, settings.cloudModel.trim());

    return ListView(
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 110),
      children: [
        BentoCard(
          padding: const EdgeInsets.all(11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppIconInline('cloud', color: AppAccent.sky),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'مدل‌های ابری اختیاری‌اند: کلید API را وارد کنید، فهرست مدل‌های گفتار‌به‌متن را از خود ارائه‌دهنده بگیرید و یکی را انتخاب کنید. '
                  '${ref.watch(platformSupportProvider).isAndroid ? 'کلید در Android Keystore رمزنگاری می‌شود و در لاگ‌ها نوشته نمی‌شود.' : 'Keystore فقط روی اندروید است؛ در دسکتاپ کلید در فایل محلی cloud_keys.json داخل پوشهٔ دادهٔ برنامه با دسترسی محدود ‎(chmod 600) ذخیره می‌شود و هرگز در settings یا لاگ نوشته نمی‌شود.'} '
                  'اگر سرویس ابری وسط کار خطا بدهد، ضبط از دست نمی‌رود و خودکار به موتور آفلاین برمی‌گردد. '
                  'استریم زنده برای مدل‌های ابری در دسترس نیست (در پایان ضبط ارسال می‌شود).',
                  style: TextStyle(fontSize: 11.2, color: scheme.onSurfaceVariant, height: 1.65),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        BentoCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('ارائه‌دهنده', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 7),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in CloudProviderInfo.all)
                    ChoiceChip(
                      label: Text(p.labelFa, style: const TextStyle(fontSize: 11.5)),
                      selected: _providerId == p.id,
                      onSelected: (_) => _switchProvider(p.id),
                    ),
                ],
              ),
              const SizedBox(height: 7),
              Text(info.noteFa, style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.55)),
              const SizedBox(height: 10),
              TextField(
                controller: _keyCtrl,
                obscureText: true,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'کلید API ${info.labelFa}',
                  hintText: info.keyHint,
                  isDense: true,
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 8),
              if (info.id == 'custom' || _providerId == 'custom') ...[
                TextField(
                  controller: _baseCtrl,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'Base URL (سازگار با OpenAI)',
                    hintText: 'https://example.com/v1',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: TonalPillButton(
                      label: _savingKey ? 'در حال ذخیره…' : 'ذخیرهٔ کلید',
                      icon: 'lock',
                      expanded: true,
                      onPressed: _savingKey ? null : _saveKey,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GradientPillButton(
                      label: _fetching ? 'در حال دریافت…' : 'دریافت فهرست مدل‌ها',
                      icon: 'download',
                      expanded: true,
                      height: 40,
                      loading: _fetching,
                      onPressed: _fetching ? null : _fetchModels,
                    ),
                  ),
                ],
              ),
              if (_error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error, style: TextStyle(fontSize: 11.5, color: scheme.error, height: 1.6)),
                ),
              const SizedBox(height: 8),
              Text(
                'توجه: سرویس ابری فقط در صورت وصل بودن اینترنت کار می‌کند؛ صوت ضبط‌شده (WAV) به همان ارائه‌دهنده ارسال می‌شود.',
                style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (_fetching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
          )
        else if (_models.isNotEmpty) ...[
          Text('مدل‌های گفتار‌به‌متن ${info.labelFa}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          for (final m in _models)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: BentoCard(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                borderColor: currentCloudRowId == CloudConfig.modelRowIdFor(_providerId, m.id)
                    ? scheme.primary.withValues(alpha: 0.45)
                    : null,
                onTap: () => _selectCloudModel(m.id),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppAccent.sky.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const AppIcon('cloud', size: 17, color: AppAccent.sky),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.id,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                          if (m.displayName != m.id && m.displayName.isNotEmpty)
                            Text(m.displayName,
                                style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    if (currentCloudRowId == CloudConfig.modelRowIdFor(_providerId, m.id))
                      const MiniTag('فعال', AppAccent.green, icon: 'check', strong: true)
                    else
                      TonalPillButton(label: 'انتخاب', icon: 'check', onPressed: () => _selectCloudModel(m.id)),
                  ],
                ),
              ),
            ),
        ],
        if (info.id == 'custom' || _models.isEmpty) ...[
          const SizedBox(height: 6),
          BentoCard(
            padding: const EdgeInsets.all(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('نام مدل (دستی)',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _modelCtrl,
                        textDirection: TextDirection.ltr,
                        decoration: const InputDecoration(
                          hintText: 'مثلاً whisper-1 یا whisper-large-v3',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    FilledButton(
                      onPressed: () => _selectCloudModel(_modelCtrl.text),
                      child: const Text('انتخاب'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        BentoCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppIconInline('sparkles', color: AppAccent.teal),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text('خلاصهٔ جلسه و ترجمهٔ زنده (مدل چت)',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'برای خلاصه و ترجمه، مدل چت یکی از ارائه‌دهنده‌های OpenAI/Groq/Gemini یا Custom را بدهید. کلید را در بخش بالا برای همان ارائه‌دهنده ذخیره کنید. بدون کلید، خلاصهٔ استخراجی آفلاین ساخته می‌شود و ترجمه پیام صریح «نیازمند مدل ابری» می‌دهد.',
                style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.55),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in CloudProviderInfo.all.where((p) => p.supportsChat))
                    ChoiceChip(
                      label: Text(p.labelFa, style: const TextStyle(fontSize: 11.5)),
                      selected: _chatProviderId == p.id,
                      onSelected: (_) => setState(() {
                        _chatProviderId = p.id;
                        if (_chatModelCtrl.text.trim().isEmpty) {
                          _chatModelCtrl.text = p.defaultChatModel;
                        }
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _chatModelCtrl,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: 'نام مدل خلاصه/ترجمه',
                  hintText: CloudProviderInfo.byId(_chatProviderId).defaultChatModel.isEmpty
                      ? 'مثلاً gpt-4o-mini'
                      : CloudProviderInfo.byId(_chatProviderId).defaultChatModel,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TonalPillButton(label: 'ذخیرهٔ تنظیمات خلاصه/ترجمه', icon: 'check', onPressed: _saveChatSettings),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (models.any((m) => m.runtime == 'cloud'))
          BentoCard(
            padding: const EdgeInsets.all(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('مدل‌های ابری ثبت‌شده',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                for (final m in models.where((m) => m.runtime == 'cloud'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Row(
                      children: [
                        const AppIcon('cloud', size: 15, color: AppAccent.sky),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(m.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)),
                        ),
                        if (settings.selectedModelId == m.id)
                          const MiniTag('فعال', AppAccent.green, icon: 'check', strong: true)
                        else
                          TextButton(
                            onPressed: () => ref.read(modelsProvider.notifier).select(m),
                            child: const Text('انتخاب'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
