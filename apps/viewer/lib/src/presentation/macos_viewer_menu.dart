import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import '../domain/viewer_shortcuts.dart';
import 'components/app_text_input_scope.dart';

class MacViewerMenu extends StatelessWidget {
  const MacViewerMenu({
    super.key,
    required this.child,
    required this.execute,
    required this.binding,
    required this.hasImage,
    required this.hasNavigation,
    required this.readOnly,
    required this.settingsOpen,
    required this.share,
  });

  final Widget child;
  final ValueChanged<ViewerCommand> execute;
  final ViewerShortcutBinding Function(ViewerCommand) binding;
  final bool hasImage;
  final bool hasNavigation;
  final bool readOnly;
  final bool settingsOpen;
  final VoidCallback share;
  static const channel = MethodChannel('shenview/mac_integration');

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.macOS) return child;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    String copy(String zh, String en) => chinese ? zh : en;
    return ListenableBuilder(
      listenable: FocusManager.instance,
      child: child,
      builder: (context, child) {
        final editing = focusedTextEditor != null;
        final viewing = hasImage && !settingsOpen && !editing;
        void editText(Intent intent) {
          final focusContext = FocusManager.instance.primaryFocus?.context;
          if (focusContext != null && focusedTextEditor != null) {
            Actions.maybeInvoke(focusContext, intent);
          }
        }

        PlatformMenuItem item(
          String label,
          ViewerCommand command, {
          bool enabled = true,
        }) {
          final key = binding(command);
          return PlatformMenuItem(
            label: label,
            shortcut: key.isAssigned
                ? SingleActivator(
                    key.key,
                    meta: key.control || key.meta,
                    control: key.physicalControl,
                    alt: key.alt,
                    shift: key.shift,
                  )
                : null,
            onSelected: enabled ? () => execute(command) : null,
          );
        }

        PlatformMenuItem edit(
          String label,
          Intent intent,
          LogicalKeyboardKey key, {
          bool shift = false,
        }) => PlatformMenuItem(
          label: label,
          shortcut: SingleActivator(key, meta: true, shift: shift),
          onSelected: editing ? () => editText(intent) : null,
        );
        return PlatformMenuBar(
          menus: [
            PlatformMenu(
              label: 'ShenView',
              menus: [
                const PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.about,
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      copy('设置…', 'Settings…'),
                      ViewerCommand.settings,
                      enabled: !settingsOpen,
                    ),
                  ],
                ),
                const PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.servicesSubmenu,
                ),
                const PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hide,
                ),
                const PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.hideOtherApplications,
                ),
                const PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.showAllApplications,
                ),
                PlatformMenuItemGroup(
                  members: [
                    PlatformMenuItem(
                      label: copy('退出 ShenView', 'Quit ShenView'),
                      shortcut: const SingleActivator(
                        LogicalKeyboardKey.keyQ,
                        meta: true,
                      ),
                      onSelected: () => channel.invokeMethod<void>('close'),
                    ),
                  ],
                ),
              ],
            ),
            PlatformMenu(
              label: copy('文件', 'File'),
              menus: [
                item(
                  copy('打开图片…', 'Open Image…'),
                  ViewerCommand.openFile,
                  enabled: !settingsOpen,
                ),
                item(
                  copy('打开文件夹…', 'Open Folder…'),
                  ViewerCommand.openFolder,
                  enabled: !settingsOpen,
                ),
                item(
                  copy('新建窗口', 'New Window'),
                  ViewerCommand.newWindow,
                  enabled: !settingsOpen,
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      copy('在 Finder 中显示', 'Show in Finder'),
                      ViewerCommand.reveal,
                      enabled: viewing,
                    ),
                    item(
                      copy('另存原图…', 'Save Original As…'),
                      ViewerCommand.saveOriginal,
                      enabled: viewing,
                    ),
                    PlatformMenuItem(
                      label: copy('分享…', 'Share…'),
                      onSelected: viewing ? share : null,
                    ),
                    item(
                      copy('打印…', 'Print…'),
                      ViewerCommand.print,
                      enabled: viewing,
                    ),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    PlatformMenuItem(
                      label: copy('关闭窗口', 'Close Window'),
                      shortcut: const SingleActivator(
                        LogicalKeyboardKey.keyW,
                        meta: true,
                      ),
                      onSelected: () => channel.invokeMethod<void>('close'),
                    ),
                  ],
                ),
              ],
            ),
            PlatformMenu(
              label: copy('编辑', 'Edit'),
              menus: [
                edit(
                  copy('撤销', 'Undo'),
                  const UndoTextIntent(SelectionChangedCause.keyboard),
                  LogicalKeyboardKey.keyZ,
                ),
                edit(
                  copy('重做', 'Redo'),
                  const RedoTextIntent(SelectionChangedCause.keyboard),
                  LogicalKeyboardKey.keyZ,
                  shift: true,
                ),
                PlatformMenuItemGroup(
                  members: [
                    edit(
                      copy('剪切', 'Cut'),
                      const CopySelectionTextIntent.cut(
                        SelectionChangedCause.keyboard,
                      ),
                      LogicalKeyboardKey.keyX,
                    ),
                    PlatformMenuItem(
                      label: copy('复制', 'Copy'),
                      shortcut: const SingleActivator(
                        LogicalKeyboardKey.keyC,
                        meta: true,
                      ),
                      onSelected: editing
                          ? () => editText(CopySelectionTextIntent.copy)
                          : viewing
                          ? () => execute(ViewerCommand.copyFile)
                          : null,
                    ),
                    edit(
                      copy('粘贴', 'Paste'),
                      const PasteTextIntent(SelectionChangedCause.keyboard),
                      LogicalKeyboardKey.keyV,
                    ),
                    edit(
                      copy('全选', 'Select All'),
                      const SelectAllTextIntent(SelectionChangedCause.keyboard),
                      LogicalKeyboardKey.keyA,
                    ),
                  ],
                ),
                item(
                  copy('复制图片路径', 'Copy Image Path'),
                  ViewerCommand.copyPath,
                  enabled: viewing && !readOnly,
                ),
                item(
                  copy('移到废纸篓…', 'Move to Trash…'),
                  ViewerCommand.deleteFile,
                  enabled: viewing && !readOnly,
                ),
              ],
            ),
            PlatformMenu(
              label: copy('图片', 'Image'),
              menus: [
                item(
                  copy('上一张', 'Previous Image'),
                  ViewerCommand.previousImage,
                  enabled: viewing && hasNavigation,
                ),
                item(
                  copy('下一张', 'Next Image'),
                  ViewerCommand.nextImage,
                  enabled: viewing && hasNavigation,
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      copy('放大', 'Zoom In'),
                      ViewerCommand.zoomIn,
                      enabled: viewing,
                    ),
                    item(
                      copy('缩小', 'Zoom Out'),
                      ViewerCommand.zoomOut,
                      enabled: viewing,
                    ),
                    item(
                      copy('实际大小', 'Actual Size'),
                      ViewerCommand.actualSize,
                      enabled: viewing,
                    ),
                    item(
                      copy('适应窗口', 'Fit to Window'),
                      ViewerCommand.autoFit,
                      enabled: viewing,
                    ),
                  ],
                ),
                PlatformMenuItemGroup(
                  members: [
                    item(
                      copy('顺时针旋转', 'Rotate Clockwise'),
                      ViewerCommand.rotate,
                      enabled: viewing,
                    ),
                    item(
                      copy('水平翻转', 'Flip Horizontally'),
                      ViewerCommand.flip,
                      enabled: viewing,
                    ),
                  ],
                ),
              ],
            ),
            PlatformMenu(
              label: copy('显示', 'View'),
              menus: [
                item(
                  copy('目录', 'Directory'),
                  ViewerCommand.toggleDirectory,
                  enabled: !settingsOpen,
                ),
                item(
                  copy('缩略图', 'Thumbnails'),
                  ViewerCommand.toggleThumbnails,
                  enabled: !settingsOpen,
                ),
                item(
                  copy('信息', 'Information'),
                  ViewerCommand.toggleInfo,
                  enabled: !settingsOpen,
                ),
                item(copy('全屏', 'Full Screen'), ViewerCommand.fullscreen),
                item(
                  copy('无边框', 'Borderless'),
                  ViewerCommand.borderless,
                  enabled: !settingsOpen,
                ),
              ],
            ),
            PlatformMenu(
              label: copy('窗口', 'Window'),
              menus: const [
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.minimizeWindow,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.zoomWindow,
                ),
                PlatformProvidedMenuItem(
                  type: PlatformProvidedMenuItemType.arrangeWindowsInFront,
                ),
              ],
            ),
          ],
          child: child!,
        );
      },
    );
  }
}
