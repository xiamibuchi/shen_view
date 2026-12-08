import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../application/file_association_service.dart';
import 'components/app_button.dart';
import 'components/app_dialog.dart';
import 'components/app_switch.dart';
import 'components/app_text_action.dart';
import 'theme/app_styles.dart';
import 'theme/app_theme.dart';
import 'theme/app_tokens.dart';

class FileAssociationsDialog extends StatefulWidget {
  const FileAssociationsDialog({
    this.service = const FileAssociationService(),
    super.key,
  });
  final FileAssociationService service;

  @override
  State<FileAssociationsDialog> createState() => _FileAssociationsDialogState();
}

class _FileAssociationsDialogState extends State<FileAssociationsDialog>
    with WidgetsBindingObserver {
  FileAssociationState? _state;
  Set<String> _selected = {};
  bool _busy = true;
  String? _message;
  bool _failed = false;

  String _copy(String zh, String en) =>
      AppLocalizations.of(context)!.localeName.startsWith('zh') ? zh : en;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) {
      _load(preserveSelection: true);
    }
  }

  Future<void> _load({bool preserveSelection = false}) async {
    final pending = _state?.isMacOS == true
        ? _selected.difference(_state!.defaults)
        : <String>{};
    if (mounted) setState(() => _busy = true);
    try {
      final state = await widget.service.read();
      if (!mounted) return;
      setState(() {
        _state = state;
        if (state.isMacOS) {
          _selected = {...state.defaults, if (preserveSelection) ...pending};
        } else if (!preserveSelection) {
          _selected = {...state.registered};
        }
        _busy = false;
        _failed = false;
        _message = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
          _message = _copy(
            '读取文件关联失败，请重试。',
            'Unable to read file associations. Try again.',
          );
        });
      }
    }
  }

  Future<void> _save() async {
    final requested = _state!.isMacOS
        ? _selected.difference(_state!.defaults)
        : {..._selected};
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.service.update(requested);
      await _load();
      if (mounted && !_failed) {
        final unconfirmed = requested.difference(_state!.defaults).toList()
          ..sort();
        if (_state!.isMacOS && unconfirmed.isNotEmpty) {
          final formats = unconfirmed.map((ext) => '.$ext').join(', ');
          setState(() {
            _failed = true;
            _message = _copy(
              '以下格式尚未确认为默认应用：$formats。请重试，或在 Finder 的“显示简介 → 打开方式 → 全部更改”中设置。',
              'Defaults were not confirmed for: $formats. Try again, or use Finder → Get Info → Open with → Change All.',
            );
          });
          return;
        }
        setState(
          () => _message = _state!.isMacOS
              ? _copy(
                  '已更新所选格式的默认应用。同类扩展名共享系统默认应用。',
                  'Defaults updated for selected types. Aliases share the same system default.',
                )
              : _copy(
                  '已更新打开方式候选。默认应用请在 Windows 中选择。',
                  'Open With choices updated. Select defaults in Windows.',
                ),
        );
      }
    } catch (_) {
      final mac = _state?.isMacOS ?? widget.service.isMacOS;
      if (mac) await _load();
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
          _message = mac
              ? _copy(
                  '未能完成所有更改，部分格式可能已更新。请重新读取后确认。',
                  'Not all changes completed. Some defaults may have changed; reload to check.',
                )
              : _copy(
                  '更新文件关联失败，请重试。',
                  'Unable to update file associations. Try again.',
                );
        });
      }
    }
  }

  Future<void> _openSettings() async {
    try {
      await widget.service.openSettings();
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _message = _copy(
            '无法打开系统设置，请前往 Windows 设置 → 应用 → 默认应用。',
            'Open Windows Settings → Apps → Default apps manually.',
          );
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ViewerThemeTokens.of(context);
    final packaged = _state?.isPackaged ?? false;
    final mac = _state?.isMacOS ?? widget.service.isMacOS;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppTokens.space5),
              child: Text(
                _copy('文件关联', 'File associations'),
                style: AppTextStyles.dialogTitle.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                key: const ValueKey('associations.scroll'),
                primary: false,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTokens.space5,
                ),
                child: DefaultTextStyle.merge(
                  style: AppTextStyles.control.copyWith(
                    color: tokens.textSecondary,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        mac
                            ? _copy(
                                '已由 ShenView 默认打开的格式保持勾选。选择其他格式后点“设为默认应用”，保存后会读取系统状态确认。同类扩展名（如 .jpg 与 .jpeg）会一并生效。更换为其他应用，请在 Finder 的“显示简介 → 打开方式 → 全部更改”中设置。',
                                'Types already opened by ShenView stay selected. Select additional types and choose Set as default; system defaults are checked after saving. Aliases such as .jpg and .jpeg change together. To choose another app, use Finder → Get Info → Open with → Change All.',
                              )
                            : _copy(
                                '注册为“打开方式”候选后，再到 Windows 选择默认应用。取消注册不会恢复之前的默认应用。',
                                'Register Open With choices, then select defaults in Windows. Removing choices does not restore a previous default.',
                              ),
                      ),
                      const SizedBox(height: AppTokens.space3),
                      if (packaged)
                        Text(
                          _copy(
                            'MSIX 的候选格式由安装包管理。可在 Windows 中分别选择图片和压缩包的默认应用。',
                            'MSIX file types are managed by the package. Choose image and archive defaults in Windows.',
                          ),
                        )
                      else if (_state?.mode == 'installed-system')
                        Text(
                          _copy(
                            '修改安装版的打开方式候选需要管理员权限，并对所有用户生效。默认应用由各用户自行选择。',
                            'Changing installed Open With choices requires administrator approval and applies to all users. Each user chooses their own defaults.',
                          ),
                        )
                      else if (_state?.mode == 'portable' ||
                          _state?.mode == 'scoop')
                        Text(
                          _copy(
                            '关联指向当前副本。移动目录后，请重新注册；删除前可取消下方全部格式并应用。',
                            'Choices point to this copy. Register again after moving it; clear all choices and apply before deleting it.',
                          ),
                        ),
                      if (_state != null) ...[
                        const SizedBox(height: AppTokens.space3),
                        _group(
                          _copy('图片', 'Images'),
                          FileAssociationFormats.images,
                          packaged,
                          tokens,
                        ),
                        const SizedBox(height: AppTokens.space4),
                        _group(
                          _copy('压缩包与漫画', 'Archives & comics'),
                          FileAssociationFormats.archives,
                          packaged,
                          tokens,
                        ),
                      ],
                      const SizedBox(height: AppTokens.space3),
                      if (!mac)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: AppTextAction(
                            label: _copy(
                              '在 Windows 中选择默认应用',
                              'Choose defaults in Windows',
                            ),
                            onPressed: _busy ? null : _openSettings,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_message != null || _busy)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTokens.space5,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_message != null) ...[
                      const SizedBox(height: AppTokens.space3),
                      Text(
                        _message!,
                        style: AppTextStyles.bodySmall.copyWith(
                          color: _failed ? tokens.danger : tokens.textSecondary,
                        ),
                      ),
                    ],
                    if (_failed && !_busy)
                      AppTextAction(
                        label: _copy('重试', 'Retry'),
                        onPressed: _load,
                      ),
                    if (_busy) ...[
                      const SizedBox(height: AppTokens.space3),
                      Text(_copy('正在处理…', 'Working…')),
                    ],
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(AppTokens.space5),
              child: AppDialogActions(
                children: [
                  AppButton(
                    label: _copy('关闭', 'Close'),
                    variant: AppButtonVariant.neutral,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  if (!packaged)
                    AppButton(
                      key: const ValueKey('associations.apply'),
                      label: mac
                          ? _copy('设为默认应用', 'Set as default')
                          : _copy('应用', 'Apply'),
                      variant: AppButtonVariant.accent,
                      onPressed:
                          _busy ||
                              _state == null ||
                              (mac &&
                                  _selected
                                      .difference(_state!.defaults)
                                      .isEmpty)
                          ? null
                          : _save,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _group(
    String title,
    Set<String> extensions,
    bool packaged,
    ViewerThemeTokens tokens,
  ) {
    final currentDefaults = _state!.isMacOS ? _state!.defaults : <String>{};
    final selectable = extensions.difference(currentDefaults);
    final all = selectable.isNotEmpty && selectable.every(_selected.contains);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: AppTextStyles.label.copyWith(color: tokens.textTertiary),
              ),
            ),
            if (!packaged)
              AppTextAction(
                label: all
                    ? (_state!.isMacOS
                          ? _copy('取消选择', 'Clear selection')
                          : _copy('全部取消', 'Clear all'))
                    : _copy('全选', 'Select all'),
                onPressed: _busy || selectable.isEmpty
                    ? null
                    : () => setState(() {
                        all
                            ? _selected.removeAll(selectable)
                            : _selected.addAll(selectable);
                      }),
              ),
          ],
        ),
        for (final ext in extensions.toList()..sort())
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: AppSwitch(
              key: ValueKey('association.$ext'),
              label: '.$ext',
              description: _state!.defaults.contains(ext)
                  ? _copy('当前默认应用', 'Current default app')
                  : null,
              value: _selected.contains(ext),
              enabled: !packaged && !_busy && !currentDefaults.contains(ext),
              onChanged: (value) => setState(() {
                value ? _selected.add(ext) : _selected.remove(ext);
              }),
            ),
          ),
      ],
    );
  }
}
