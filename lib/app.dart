import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/constants.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/formatters.dart';
import 'core/utils/security_guard.dart';
import 'features/shell/main_shell.dart';
import 'models/app_settings.dart';
import 'models/enums.dart';
import 'core/l10n/app_language.dart';
import 'providers/app_providers.dart';
import 'services/suwayomi_bridge_service.dart';

class KomiFlowApp extends ConsumerWidget {
  const KomiFlowApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final isAmoled = settings.themeOption == AppThemeOption.amoled;
    final language = AppLanguage.fromCode(settings.appLanguage);
    AppLang.current = language;

    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      themeMode: AppTheme.resolveThemeMode(settings.themeOption),
      theme: AppTheme.buildLight(settings.accentOption),
      darkTheme: AppTheme.buildDark(settings.accentOption, amoled: isAmoled),
      builder: (context, child) {
        final overlay = AppTheme.systemOverlayStyleFor(
          Theme.of(context).brightness,
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay,
          child: child ?? const SizedBox.shrink(),
        );
      },
      // Re-keying the shell (not MaterialApp) refreshes every tab in the new
      // language without re-creating the PIN gate, so the app stays unlocked.
      home: _AppSecurityGate(
        child: MainShell(key: ValueKey('shell-${language.code}')),
      ),
    );
  }
}

class _AppSecurityGate extends ConsumerStatefulWidget {
  const _AppSecurityGate({required this.child});

  final Widget child;

  @override
  ConsumerState<_AppSecurityGate> createState() => _AppSecurityGateState();
}

class _AppSecurityGateState extends ConsumerState<_AppSecurityGate>
    with WidgetsBindingObserver {
  bool _unlocked = false;
  bool _privacyBlur = false;
  bool _verifyingPin = false;
  final _pinCtrl = TextEditingController();
  String? _pinError;

  static const int _maxFailedAttempts = 5;
  int _failedAttempts = 0;
  DateTime? _lockoutUntil;
  Timer? _lockoutTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lockoutTimer?.cancel();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await SuwayomiBridgeService.instance.stopLocalServer();
    return AppExitResponse.exit;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = ref.read(settingsProvider).value;
    if (settings == null) return;
    if (!settings.secureScreen && !settings.appLockEnabled) return;

    if (state == AppLifecycleState.inactive) {
      // Blur sensitive content immediately on focus loss (Alt-Tab / recents),
      // but do NOT re-lock PIN on transient `inactive` states (Alt-Tab,
      // notification shade, or system dialogs).
      if (settings.secureScreen && !_privacyBlur) {
        setState(() => _privacyBlur = true);
      }
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      setState(() {
        if (settings.secureScreen) _privacyBlur = true;
        if (settings.appLockEnabled && settings.appLockPinHash.isNotEmpty) {
          _unlocked = false;
          _pinCtrl.clear();
          _pinError = null;
        }
      });
    } else if (state == AppLifecycleState.resumed) {
      if (_privacyBlur) {
        setState(() => _privacyBlur = false);
      }
    }
  }

  int get _remainingLockoutSeconds {
    final until = _lockoutUntil;
    if (until == null) return 0;
    final diff = until.difference(DateTime.now()).inSeconds;
    return diff > 0 ? diff : 0;
  }

  void _startLockoutTicker() {
    _lockoutTimer?.cancel();
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_remainingLockoutSeconds <= 0) {
        timer.cancel();
        setState(() {
          _lockoutUntil = null;
          _pinError = null;
        });
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _verifyPin(String expectedHash) async {
    if (_verifyingPin) return;
    final remaining = _remainingLockoutSeconds;
    if (remaining > 0) {
      setState(() {
        _pinError = tr('Terlalu banyak percobaan salah. Tunggu $remaining detik.', 'Too many wrong attempts. Wait $remaining seconds.');
      });
      return;
    }

    final entered = _pinCtrl.text.trim();
    if (entered.isEmpty) return;

    setState(() {
      _verifyingPin = true;
      _pinError = null;
    });

    final isValid = await Isolate.run(
      () => Formatters.verifyPin(entered, expectedHash),
    );
    if (!mounted) return;

    if (isValid) {
      _lockoutTimer?.cancel();
      // Seamlessly upgrade legacy v1 PIN hashes to salted PBKDF2-HMAC-SHA256 off-thread
      if (SecurityGuard.isLegacyPinHash(expectedHash)) {
        Isolate.run(() => Formatters.hashPin(entered)).then((upgraded) {
          if (!mounted) return;
          ref
              .read(settingsProvider.notifier)
              .updateSettings((s) => s.copyWith(appLockPinHash: upgraded))
              .ignore();
        }).ignore();
      }
      setState(() {
        _verifyingPin = false;
        _unlocked = true;
        _failedAttempts = 0;
        _lockoutUntil = null;
        _pinError = null;
        _pinCtrl.clear();
      });
      return;
    }

    _failedAttempts++;
    if (_failedAttempts >= _maxFailedAttempts) {
      final penaltySeconds = 30 * ((_failedAttempts - _maxFailedAttempts) + 1);
      _lockoutUntil =
          DateTime.now().add(Duration(seconds: penaltySeconds.clamp(30, 300)));
      _startLockoutTicker();
      setState(() {
        _verifyingPin = false;
        _pinError =
            tr('Terlalu banyak percobaan salah. Tunggu $_remainingLockoutSeconds detik.', 'Too many wrong attempts. Wait $_remainingLockoutSeconds seconds.');
        _pinCtrl.clear();
      });
    } else {
      final left = _maxFailedAttempts - _failedAttempts;
      setState(() {
        _verifyingPin = false;
        _pinError = tr('PIN salah ($left kesempatan tersisa sebelum jeda)', 'Wrong PIN ($left attempts left before a pause)');
        _pinCtrl.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);

    // Prevent cold-start flash bypass: never render the library before lock state is loaded
    if (settingsAsync.isLoading && !settingsAsync.hasValue) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                AppConstants.appLogoAsset,
                width: 72,
                height: 72,
              ),
              const SizedBox(height: 16),
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ],
          ),
        ),
      );
    }

    final settings = settingsAsync.value ?? const AppSettings();
    final mustLock = settings.appLockEnabled &&
        settings.appLockPinHash.isNotEmpty &&
        !_unlocked;
    final lockoutSec = _remainingLockoutSeconds;

    return Stack(
      children: [
        if (!mustLock) widget.child else const SizedBox.expand(),
        if (_privacyBlur)
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                color: Theme.of(context)
                    .colorScheme
                    .surface
                    .withValues(alpha: 0.85),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      AppConstants.appLogoAsset,
                      width: 68,
                      height: 68,
                    ),
                    const SizedBox(height: 10),
                    Text(tr('${AppConstants.appName} Diamankan', '${AppConstants.appName} secured')),
                  ],
                ),
              ),
            ),
          ),
        if (mustLock)
          Positioned.fill(
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          AppConstants.appLogoAsset,
                          width: 76,
                          height: 76,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          tr('${AppConstants.appName} Terkunci', '${AppConstants.appName} locked'),
                          style: Theme.of(context)
                              .textTheme
                              .titleLarge
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          lockoutSec > 0
                              ? tr('Terkunci sementara ($lockoutSec dtk)', 'Temporarily locked ($lockoutSec s)')
                              : tr('Masukkan PIN untuk melanjutkan', 'Enter your PIN to continue'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 18),
                        TextField(
                          controller: _pinCtrl,
                          enabled: lockoutSec == 0 && !_verifyingPin,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          autofocus: true,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            hintText: '••••',
                            errorText: _pinError,
                          ),
                          onSubmitted: (_) => _verifyPin(settings.appLockPinHash),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: lockoutSec > 0 || _verifyingPin
                                ? null
                                : () => _verifyPin(settings.appLockPinHash),
                            child: _verifyingPin
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    lockoutSec > 0
                                        ? tr('Tunggu $lockoutSec dtk', 'Wait $lockoutSec s')
                                        : tr('Buka Kunci', 'Unlock'),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
