import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:musify/widgets/mini_player_bottom_space.dart';

bool _isBottomSheetOpen = false;
NavigatorState? _activeSheetNavigator;
ModalRoute<dynamic>? _activeSheetRoute;

/// Pops the current route only when it is still active and topmost on its [Navigator].
void popActiveRouteSafely<T extends Object?>(
  BuildContext context, [
  T? result,
]) {
  final navigator = Navigator.maybeOf(context);
  final route = ModalRoute.of(context);
  if (navigator != null &&
      (route == null || route.isCurrent) &&
      navigator.canPop()) {
    navigator.pop<T>(result);
  }
}

Future<void> showCustomBottomSheet(
  BuildContext context,
  Widget content, {
  Color? backgroundColor,
  bool useScrollView = true,
}) async {
  if (_isBottomSheetOpen) return;
  _isBottomSheetOpen = true;

  final size = MediaQuery.sizeOf(context);
  final colorScheme = Theme.of(context).colorScheme;
  _activeSheetNavigator = Navigator.of(context, rootNavigator: true);

  try {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      builder: (sheetContext) {
        _activeSheetRoute = ModalRoute.of(sheetContext);
        final child = Container(
          decoration: BoxDecoration(
            color: backgroundColor ?? colorScheme.surfaceContainerLow,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: GestureDetector(
                  onTap: () => popActiveRouteSafely(sheetContext),
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: size.width * 0.92,
                  maxHeight: size.height * 0.65,
                ),
                child: useScrollView
                    ? SingleChildScrollView(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: content,
                      )
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: content,
                      ),
              ),
              const MiniPlayerBottomSpace(),
            ],
          ),
        );

        if (backgroundColor != null) {
          return ClipRRect(
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(24),
              topRight: Radius.circular(24),
            ),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 15, sigmaY: 15),
              child: child,
            ),
          );
        }
        return child;
      },
    );
  } finally {
    _isBottomSheetOpen = false;
    _activeSheetNavigator = null;
    _activeSheetRoute = null;
  }
}

void closeCurrentBottomSheet() {
  final route = _activeSheetRoute;
  final navigator = _activeSheetNavigator;
  _isBottomSheetOpen = false;
  _activeSheetNavigator = null;
  _activeSheetRoute = null;

  if (route == null || navigator == null || !route.isActive) return;

  try {
    if (route.isCurrent && navigator.canPop()) {
      navigator.pop();
    } else if (navigator.mounted) {
      navigator.removeRoute(route);
    }
  } catch (_) {}
}
