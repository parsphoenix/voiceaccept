import 'package:material_ui/material_ui.dart';

/// Responsive desktop wrapper: centers the page content and caps its width so
/// cards and forms do not stretch awkwardly across 1920 px screens. On phone
/// widths (below [maxWidth]) it is a no-op — the layout stays exactly as
/// before (same Bento Glass light/dark aesthetic).
///
/// Use only inside a bounded-height parent (Scaffold body, SafeArea, …).
class DesktopContentFrame extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const DesktopContentFrame({
    super.key,
    this.maxWidth = contentMaxWidth,
    required this.child,
  });

  /// Cards / lists cap (~960–1100 px per the desktop design brief).
  static const double contentMaxWidth = 1080;

  /// Bottom glass dock cap so it reads as a compact pill on wide screens.
  static const double dockMaxWidth = 640;

  /// Spacious Focus View cap.
  static const double focusMaxWidth = 940;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        key: const ValueKey('desktop-content-frame'),
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: child,
        ),
      ),
    );
  }
}

/// Centers and caps the floating bottom dock on wide desktop windows.
class DesktopDockFrame extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const DesktopDockFrame({
    super.key,
    this.maxWidth = DesktopContentFrame.dockMaxWidth,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // heightFactor: 1 keeps the bottom bar's height equal to the dock itself
    // (a plain Center would expand the whole bottomNavigationBar slot).
    return Align(
      alignment: Alignment.bottomCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        key: const ValueKey('desktop-dock-frame'),
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
