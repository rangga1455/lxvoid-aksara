import 'package:material_ui/material_ui.dart';

import '../utils/friendly_error.dart';
import '../l10n/app_language.dart';

/// Uniform empty-state layout used across Library, Updates, History, Sources,
/// Extensions, Stats, Download Queue, and Source Browse:
/// icon + title + 1-sentence explanation + optional action button.
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 24,
            vertical: compact ? 20 : 32,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: compact ? 42 : 56,
                color: cs.onSurfaceVariant.withValues(alpha: 0.55),
              ),
              SizedBox(height: compact ? 10 : 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: (compact
                        ? theme.textTheme.titleSmall
                        : theme.textTheme.titleMedium)
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: compact ? 13 : 14,
                ),
              ),
              if (action != null) ...[
                SizedBox(height: compact ? 12 : 16),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Uniform loading-state layout with optional short status label.
class LoadingStateView extends StatelessWidget {
  const LoadingStateView({
    super.key,
    this.message,
    this.foregroundColor,
  });

  final String? message;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final muted =
        foregroundColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            if (message != null && message!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 13.5),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Uniform friendly error view with optional Retry button and a "Lihat detail"
/// button that exposes the raw technical exception inside a dialog.
class ErrorStateView extends StatelessWidget {
  const ErrorStateView({
    super.key,
    required this.error,
    this.title,
    this.onRetry,
    this.onOpenWebView,
    this.compact = false,
    this.foregroundColor,
    this.mutedColor,
  });

  final Object error;
  final String? title;
  final VoidCallback? onRetry;
  final VoidCallback? onOpenWebView;
  final bool compact;
  final Color? foregroundColor;
  final Color? mutedColor;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final info = FriendlyError.describe(error);
    final fg = foregroundColor ?? cs.onSurface;
    final muted = mutedColor ?? cs.onSurfaceVariant;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 24,
            vertical: compact ? 18 : 28,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                info.icon,
                size: compact ? 40 : 52,
                color: cs.error.withValues(alpha: 0.85),
              ),
              SizedBox(height: compact ? 8 : 12),
              Text(
                title ?? info.title,
                textAlign: TextAlign.center,
                style: (compact
                        ? theme.textTheme.titleSmall
                        : theme.textTheme.titleMedium)
                    ?.copyWith(color: fg, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                info.message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: muted,
                  fontSize: compact ? 13 : 14,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (onRetry != null)
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(tr('Coba Lagi', 'Retry')),
                    ),
                  if (onOpenWebView != null && info.isCloudflareOrBlocked)
                    OutlinedButton.icon(
                      key: const ValueKey('error-open-webview-button'),
                      style: foregroundColor != null
                          ? OutlinedButton.styleFrom(
                              foregroundColor: fg,
                              side: BorderSide(
                                color: fg.withValues(alpha: 0.45),
                              ),
                            )
                          : null,
                      onPressed: onOpenWebView,
                      icon: const Icon(Icons.public_rounded, size: 18),
                      label: Text(tr('Buka di WebView', 'Open in WebView')),
                    ),
                  TextButton.icon(
                    style: foregroundColor != null
                        ? TextButton.styleFrom(foregroundColor: muted)
                        : null,
                    onPressed: () => FriendlyError.showDetailDialog(
                      context,
                      title: tr('Detail Error', 'Error details'),
                      technicalDetail: info.technicalDetail,
                    ),
                    icon: const Icon(Icons.info_outline_rounded, size: 17),
                    label: Text(tr('Lihat detail', 'View details')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
