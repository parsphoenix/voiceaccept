import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import 'dictation_studio_screen.dart';
import 'dictionary_screen.dart';
import 'history_snippets_screen.dart';
import 'model_hub_screen.dart';
import 'onboarding_screen.dart';
import 'providers.dart';
import 'update_provider.dart';
import 'settings_screen.dart';
import 'widgets/app_widgets.dart';
import 'widgets/desktop_frame.dart';
import 'widgets/desktop_v2_cards.dart';

class VoiceAcceptApp extends ConsumerWidget {
  const VoiceAcceptApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final mode = switch (settings.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: 'VoiceAccept',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: mode,
      locale: const Locale('fa'),
      supportedLocales: const [Locale('fa'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const _RootGate(),
    );
  }
}

class _RootGate extends ConsumerWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showOnboarding = !ref.watch(settingsProvider).tutorialDone;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      child: showOnboarding
          ? const OnboardingScreen(key: ValueKey('onboarding'))
          : const AppShell(key: ValueKey('shell')),
    );
  }
}

class _DockDestination {
  final String label;
  final String icon;

  const _DockDestination(this.label, this.icon);
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  @override
  void initState() {
    super.initState();
    // v2.0.1: non-blocking startup update check (never blocks UI, silent when
    // offline). Skipped in widget tests so flutter_test has no pending timers
    // or network calls.
    if (Platform.environment['FLUTTER_TEST'] != 'true') {
      Future.microtask(() async {
        if (!mounted) return;
        final settings = ref.read(settingsProvider);
        if (!settings.updateCheckOnStartup) return;
        try {
          await ref.read(updateControllerProvider.notifier).checkNow(silent: true);
        } catch (_) {}
      });
    }
  }

  static const _destinations = [
    _DockDestination('دیکته', 'mic'),
    _DockDestination('مدل‌ها', 'model'),
    _DockDestination('تاریخچه', 'history'),
    _DockDestination('واژه‌نامه', 'dictionary'),
    _DockDestination('تنظیمات', 'settings'),
  ];

  static const _screens = [
    DictationStudioScreen(),
    ModelHubScreen(),
    HistorySnippetsScreen(),
    DictionaryScreen(),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final index = ref.watch(shellTabProvider);
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      // Desktop polish: content is centered and capped at 1080 px on wide
      // windows; phones (narrower than the cap) keep their exact layout.
      // v2.0.0: DesktopDictationLink wires the global hotkey / pill / injection.
      body: DesktopDictationLink(
        child: DesktopContentFrame(
          child: SafeArea(
            bottom: false,
            child: IndexedStack(index: index, children: _screens),
          ),
        ),
      ),
      bottomNavigationBar: _FloatingPillDock(
        index: index,
        destinations: _destinations,
        onSelected: (i) => ref.read(shellTabProvider.notifier).set(i),
      ),
    );
  }
}

/// Sleek, compact 5-tab floating pill dock with a frosted surface, subtle
/// active pill highlight, uniform rounded icons and crisp small labels.
class _FloatingPillDock extends StatelessWidget {
  final int index;
  final List<_DockDestination> destinations;
  final ValueChanged<int> onSelected;

  const _FloatingPillDock({
    required this.index,
    required this.destinations,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 8 + bottomInset),
      // Desktop polish: the glass dock stays a compact pill (≤ 640 px) on wide
      // screens instead of stretching across 1920 px windows.
      child: DesktopDockFrame(
        child: ClipRRect(
        borderRadius: BorderRadius.circular(BentoRadius.nav),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            height: 58,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: (isDark ? BentoColors.darkCard : Colors.white).withValues(alpha: isDark ? 0.88 : 0.92),
              borderRadius: BorderRadius.circular(BentoRadius.nav),
              border: Border.all(
                color: isDark ? BentoColors.darkBorder : BentoColors.lightBorder,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.09),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              children: [
                for (var i = 0; i < destinations.length; i++)
                  Expanded(
                    child: _DockItem(
                      key: ValueKey('dock-${destinations[i].icon}'),
                      destination: destinations[i],
                      selected: i == index,
                      onTap: () => onSelected(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  final _DockDestination destination;
  final bool selected;
  final VoidCallback onTap;

  const _DockItem({super.key, required this.destination, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? scheme.primary.withValues(alpha: isDark ? 0.20 : 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                destination.icon,
                size: 19,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 2),
              Text(
                destination.label,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  fontSize: BentoText.navLabel,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
