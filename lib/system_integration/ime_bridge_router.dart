/// v1.7.0 — pure-Dart policy mirror of the native `ImeBridge` used by the
/// floating bubble (see `android/.../ImeBridge.kt`).
///
/// The floating bubble lives in native Kotlin, so this file defines the same
/// routing rules in Dart for unit tests and for any Flutter UI that wants to
/// explain what the bubble will do:
///
///  - **VoiceAccept keyboard is the active IME** → final text is committed
///    directly into the focused text box via the in-process ImeBridge
///    (no AccessibilityService, no clipboard overwrite) and the badge reads
///    «درج شد».
///  - **Another keyboard (e.g. Gboard) is active / commit failed** → the text
///    is copied to the clipboard, the State 3 card shows «کپی شد» plus a
///    tappable hint to pick the VoiceAccept keyboard (which opens the system
///    input-method picker), and the user can tap ✓ to copy again.
///
/// While recording, partial text may stream into the IME as composing text
/// (`setComposingText`) only when the VoiceAccept keyboard is active; on stop
/// the composing region is replaced by the final commit (or cleared on
/// cancel/error) so no word is duplicated.
enum ImeInsertRoute { directCommit, clipboard }

class ImeInsertDecision {
  /// Where the final text goes.
  final ImeInsertRoute route;

  /// Badge shown on the State 3 card («درج شد» / «کپی شد»).
  final String badge;

  /// Non-intrusive Persian hint for the clipboard fallback; null when the
  /// text was inserted directly.
  final String? hint;

  /// Whether the State 3 live/ready card should be visible.
  final bool showCard;

  /// True when the router must put the text on the clipboard itself.
  final bool copyToClipboard;

  /// True when the router must call `ImeBridge.commitText(text)`.
  final bool commitViaIme;

  /// True when the hint offers a tap action opening the system IME picker.
  final bool offerImePicker;

  /// True when partial text should stream as composing text (ImeBridge).
  final bool streamComposing;

  const ImeInsertDecision({
    required this.route,
    required this.badge,
    this.hint,
    this.showCard = true,
    this.copyToClipboard = false,
    this.commitViaIme = false,
    this.offerImePicker = false,
    this.streamComposing = false,
  });
}

class ImeInsertRouter {
  ImeInsertRouter._();

  static const String insertedBadge = 'درج شد';
  static const String copiedBadge = 'کپی شد';
  static const String clipboardHint = 'برای درج خودکار، کیبورد VoiceAccept را انتخاب کنید';
  static const String listeningLabel = 'گوش می‌دهم…';
  static const String transcribingLabel = 'در حال رونویسی…';

  static const ImeInsertDecision _hidden = ImeInsertDecision(
    route: ImeInsertRoute.clipboard,
    badge: '',
    showCard: false,
  );

  /// Routing for the finalized transcript.
  ///
  /// [imeActive] — VoiceAccept IME is showing with a live input connection and
  /// is not itself recording. [commitSucceeded] — result of
  /// `ImeBridge.commitText` (pass true only when it actually returned true).
  static ImeInsertDecision forFinalText({
    required bool imeActive,
    required String text,
    bool commitSucceeded = true,
  }) {
    if (text.trim().isEmpty) return _hidden;
    if (imeActive && commitSucceeded) {
      return const ImeInsertDecision(
        route: ImeInsertRoute.directCommit,
        badge: insertedBadge,
        hint: null,
        showCard: true,
        copyToClipboard: false,
        commitViaIme: true,
        offerImePicker: false,
      );
    }
    return const ImeInsertDecision(
      route: ImeInsertRoute.clipboard,
      badge: copiedBadge,
      hint: clipboardHint,
      showCard: true,
      copyToClipboard: true,
      commitViaIme: false,
      offerImePicker: true,
    );
  }

  /// Routing for a live partial transcript: only the VoiceAccept IME can show
  /// composing text in the focused field; other keyboards show it in the card.
  static ImeInsertDecision forPartial({
    required bool imeActive,
    required String text,
  }) {
    if (text.trim().isEmpty) return _hidden;
    if (imeActive) {
      return const ImeInsertDecision(
        route: ImeInsertRoute.directCommit,
        badge: listeningLabel,
        hint: null,
        showCard: true,
        streamComposing: true,
      );
    }
    return const ImeInsertDecision(
      route: ImeInsertRoute.clipboard,
      badge: listeningLabel,
      hint: null,
      showCard: true,
      streamComposing: false,
    );
  }

  /// Compact `m:ss` timer for the listening capsule (e.g. `0:04`).
  static String formatTimer(int elapsedMs) {
    final totalSeconds = elapsedMs < 0 ? 0 : elapsedMs ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}
