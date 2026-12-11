import 'dart:async';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:window_manager/window_manager.dart';

import 'l10n/app_localizations.dart';
import 'src/application/locale_controller.dart';
import 'src/application/app_info.dart';
import 'src/application/startup_trace.dart';
import 'src/application/app_instance_coordinator.dart';
import 'src/application/desktop_instance_platform.dart';
import 'src/presentation/components/app_button.dart';
import 'src/presentation/components/app_backdrop_surface.dart';
import 'src/presentation/components/app_text_input_scope.dart';
import 'src/application/app_config_store.dart';
import 'src/application/window_placement_controller.dart';
import 'src/application/window_placement_store.dart';
import 'src/domain/viewer_settings.dart';
import 'src/presentation/theme/app_theme.dart';
import 'src/presentation/theme_demo_page.dart';
import 'src/presentation/viewer_page.dart';
import 'src/presentation/startup_presentation_marker.dart';

export 'src/presentation/viewer_page.dart' show ViewerPage;
export 'src/presentation/components/form_components.dart';

class _StartupBinding extends WidgetsFlutterBinding {
  bool preparingHiddenWindow = Platform.isMacOS;

  // AppKit reports a hidden lifecycle until the window is ordered on screen.
  // The viewer still needs frames to lay out its shell before the window opens.
  @override
  bool get framesEnabled => preparingHiddenWindow || super.framesEnabled;
}

Future<void> main(List<String> arguments) async {
  StartupTrace.mark('dart.main');
  final binding = _StartupBinding();
  if (StartupTrace.compiled) StartupTrace.initialize();
  StartupTrace.mark('dart.binding_ready');
  final store = AppConfigStore();
  StartupTrace.mark('dart.settings.begin');
  final configFuture = store.readOrEmpty();
  final windowReady = windowManager.ensureInitialized();
  var request = AppLaunchRequest.fromArguments(arguments);
  final nativeRequests = <List<String>>[];
  DesktopInstancePlatform.listen(nativeRequests.add);
  final initialFilesFuture = DesktopInstancePlatform.takeInitialFiles();
  if (Platform.isMacOS) {
    // ShenView runs without App Sandbox; file_picker otherwise requires
    // sandbox-only file access entitlements before showing any panel.
    await FilePicker.skipEntitlementsChecks();
  }
  StartupTrace.mark('dart.file_picker_ready');
  await windowReady;
  StartupTrace.mark('dart.window_manager_ready');
  const themeDemoBuild = bool.fromEnvironment(
    'SHENVIEW_THEME_DEMO',
    defaultValue: false,
  );
  final themeDemo =
      themeDemoBuild ||
      arguments.any((argument) => argument.endsWith('--theme-demo'));
  const options = WindowOptions(
    size: Size(1280, 800),
    minimumSize: Size(
      WindowPlacement.minimumWidth,
      WindowPlacement.minimumHeight,
    ),
    center: true,
    title: AppInfo.englishName,
    titleBarStyle: TitleBarStyle.hidden,
    // Keep the native window surface aligned with the dark shell while the
    // Flutter child surface is being handed back after an external process
    // (for example Explorer) takes focus.
    backgroundColor: Color(0xFF1D201D),
  );
  final initialConfig = await configFuture;
  final initialSettings = ViewerSettings.fromConfig(initialConfig);
  StartupTrace.mark('dart.settings.end');
  AppInstanceCoordinator? instances;
  final initialFiles = await initialFilesFuture;
  if (initialFiles.isNotEmpty) request = AppLaunchRequest(paths: initialFiles);
  StartupTrace.mark('dart.initial_files_ready');
  try {
    if (!themeDemo) {
      StartupTrace.mark('dart.instances.begin');
      instances = await AppInstanceCoordinator.start(
        config: store,
        request: request,
        allowActivation: DesktopInstancePlatform.allowActivation,
        reuseHiddenWindow: Platform.isWindows,
        forceNewWindow: arguments
            .takeWhile((argument) => argument != '--')
            .contains('--new-window'),
      );
      StartupTrace.mark('dart.instances.end');
      if (instances == null) {
        // Let the desktop runner release its engine and platform resources.
        await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
        return;
      }
    }
  } on FileSystemException catch (error) {
    // A read-only or unavailable settings directory must not block viewing.
    // Without its coordination files this launch runs as an independent window.
    debugPrint(
      'Instance storage unavailable; opening independent window: $error',
    );
  } catch (error) {
    debugPrint('Instance startup failed: $error');
    final chinese = Platform.localeName.startsWith('zh');
    await windowManager.waitUntilReadyToShow(options);
    runApp(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    chinese ? '无法连接已有窗口或读取实例信息。请稍后重试，或关闭已有窗口后重新启动。' : 'Unable to contact the running viewer or read instance information. Retry shortly, or close the other viewer and launch again.',
                  ),
                  const SizedBox(height: 16),
                  AppButton(
                    label: chinese ? '关闭' : 'Close',
                    onPressed: () => ServicesBinding.instance.exitApplication(
                      ui.AppExitType.required,
                      1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await binding.waitUntilFirstFrameRasterized;
    await windowManager.show();
    binding.preparingHiddenWindow = false;
    return;
  }
  StartupTrace.mark('dart.window_ready.begin');
  await windowManager.waitUntilReadyToShow(options);
  StartupTrace.mark('dart.window_ready.end');
  final placement = themeDemo
      ? null
      : WindowPlacementController(WindowPlacementStore(store));
  try {
    StartupTrace.mark('dart.placement.begin');
    await placement?.restore(initialConfig: initialConfig);
    StartupTrace.mark('dart.placement.end');
  } catch (error) {
    debugPrint('Unable to restore window placement: $error');
  }
  final localeController = AppLocaleController();
  localeController.setPreference(initialSettings.localeCode);
  void updateWindowTitle() {
    final language =
        localeController.locale?.languageCode ?? Platform.localeName;
    unawaited(windowManager.setTitle(AppInfo.localizedName(language)));
  }

  localeController.addListener(updateWindowTitle);
  updateWindowTitle();
  binding.deferFirstFrame();
  StartupTrace.mark('dart.run_app');
  runApp(
    ShenViewApp(
      initialPath: themeDemo || request.paths.isEmpty
          ? null
          : request.paths.first,
      instanceCoordinator: instances,
      windowPlacement: placement,
      pendingNativeRequests: nativeRequests,
      additionalPaths: request.paths.skip(1).toList(),
      localeController: localeController,
      initialThemeMode: initialSettings.themeMode,
      initialSettings: initialSettings,
      onStartupReady: binding.allowFirstFrame,
      configStore: store,
      themeDemo: themeDemo,
    ),
  );
  if (themeDemo) binding.allowFirstFrame();
  await binding.waitUntilFirstFrameRasterized;
  await windowManager.show();
  binding.preparingHiddenWindow = false;
  StartupTrace.mark('dart.window_shown');
  await windowManager.focus();
  await placement?.start();
}

class ShenViewApp extends StatefulWidget {
  const ShenViewApp({
    super.key,
    this.initialPath,
    this.instanceCoordinator,
    this.windowPlacement,
    this.pendingNativeRequests = const [],
    this.additionalPaths = const [],
    this.localeController,
    this.initialThemeMode = ViewerThemeMode.dark,
    this.initialSettings,
    this.onStartupReady,
    this.configStore,
    this.themeDemo = false,
  });

  final String? initialPath;
  final AppInstanceCoordinator? instanceCoordinator;
  final WindowPlacementController? windowPlacement;
  final List<List<String>> pendingNativeRequests;
  final List<String> additionalPaths;
  final AppLocaleController? localeController;
  final ViewerThemeMode initialThemeMode;
  final ViewerSettings? initialSettings;
  final VoidCallback? onStartupReady;
  final AppConfigStore? configStore;
  final bool themeDemo;

  @override
  State<ShenViewApp> createState() => _ShenViewAppState();
}

class _ShenViewAppState extends State<ShenViewApp> {
  late ViewerThemeMode _themeMode = widget.initialThemeMode;

  // Flutter's Windows accessibility bridge currently has an open AXTree
  // corruption bug when dynamic overlays (menus/tooltips) are attached and
  // removed. Keep an opt-in switch so the workaround can be removed once the
  // engine fix is available without changing the application code again.
  static const _enableWindowsSemantics = bool.fromEnvironment(
    'SHENVIEW_ENABLE_WINDOWS_SEMANTICS',
    defaultValue: false,
  );

  void _setThemeMode(ViewerThemeMode mode) {
    if (_themeMode == mode) return;
    setState(() => _themeMode = mode);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.localeController;
    if (controller == null) return _buildApp(null);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) => _buildApp(controller),
    );
  }

  Widget _buildApp(AppLocaleController? controller) {
    final app = MaterialApp(
      builder: StartupTrace.compiled
          ? (context, child) => StartupPresentationMarker(child: child!)
          : null,
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
      locale: controller?.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      // The viewer and settings page share the same tokenized light/dark
      // themes. The review page remains available with --theme-demo.
      themeMode: switch (_themeMode) {
        ViewerThemeMode.system => ThemeMode.system,
        ViewerThemeMode.light => ThemeMode.light,
        ViewerThemeMode.dark => ThemeMode.dark,
      },
      home: widget.themeDemo
          ? const ThemeDemoPage()
          : ViewerPage(
              initialSettings: widget.initialSettings,
              onStartupReady: widget.onStartupReady,
              keepProcessOnClose: Platform.isMacOS || Platform.isWindows,
              configStore: widget.configStore,
              initialPath: widget.initialPath,
              instanceCoordinator: widget.instanceCoordinator,
              windowPlacement: widget.windowPlacement,
              pendingNativeRequests: widget.pendingNativeRequests,
              additionalPaths: widget.additionalPaths,
              localeController: controller,
              onThemeModeChanged: _setThemeMode,
            ),
    );
    final textInputApp = AppTextInputScope(
      child: AppMaterialEffects(child: app),
    );
    if (Platform.isWindows && !_enableWindowsSemantics) {
      return ExcludeSemantics(child: textInputApp);
    }
    return textInputApp;
  }
}
