import 'package:material_ui/material_ui.dart';

/// Shows a short status message that always disappears on its own.
///
/// Two things made the old snackbars look "stuck":
/// * In this Material version a [SnackBar] with an action defaults to
///   `persist: true`, so it never times out until the action is tapped.
/// * Each tap queued another snackbar behind the visible one, so tapping a
///   check button several times kept the bar on screen for a long time.
///
/// This helper replaces the visible snackbar instead of queueing behind it,
/// forces `persist: false`, and adds a close button.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? showAppSnackBar(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  Duration? duration,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return null;
  return showAppSnackBarOn(
    messenger,
    message,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );
}

/// Same as [showAppSnackBar] for callers that captured the messenger before
/// an async gap (for example after closing a bottom sheet).
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showAppSnackBarOn(
  ScaffoldMessengerState messenger,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  Duration? duration,
}) {
  final hasAction = actionLabel != null && onAction != null;
  messenger
    ..clearSnackBars()
    ..removeCurrentSnackBar(reason: SnackBarClosedReason.remove);
  return messenger.showSnackBar(
    buildAppSnackBar(
      message,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration ??
          (hasAction ? const Duration(seconds: 6) : const Duration(seconds: 3)),
    ),
  );
}

/// The [SnackBar] used by [showAppSnackBar]; exposed for tests.
SnackBar buildAppSnackBar(
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  final hasAction = actionLabel != null && onAction != null;
  return SnackBar(
    content: Text(message),
    duration: duration,
    persist: false,
    showCloseIcon: true,
    behavior: SnackBarBehavior.floating,
    action: hasAction
        ? SnackBarAction(label: actionLabel, onPressed: onAction)
        : null,
  );
}
