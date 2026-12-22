import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/page/settings_page/cpfeedback_key.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:github/github.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:go_router/go_router.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class CreateIssueTile extends StatelessWidget {
  const CreateIssueTile({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      description: "报告问题",
      action: FilledButton.icon(
        onPressed: () => context.push(app_paths.SETTINGS_ISSUE_PAGE),
        label: const Text("创建问题"),
        icon: const Icon(Symbols.help),
      ),
    );
  }
}

class SettingsIssuePage extends StatefulWidget {
  const SettingsIssuePage({super.key});

  @override
  State<SettingsIssuePage> createState() => _SettingsIssuePageState();
}

class _SettingsIssuePageState extends State<SettingsIssuePage> {
  final titleEditingController = TextEditingController();
  final descEditingController = TextEditingController();
  final logEditingController = TextEditingController();
  final submitBtnController = WidgetStatesController();
  bool _hotkeysPaused = false;

  @override
  void dispose() {
    if (_hotkeysPaused) HotkeysHelper.resumeHotKeys();
    titleEditingController.dispose();
    descEditingController.dispose();
    logEditingController.dispose();
    submitBtnController.dispose();
    super.dispose();
  }

  Future<void> createIssue() async {
    if (CPFEEDBACK_KEY.trim().isEmpty) {
      showTextOnSnackBar("当前版本未配置反馈令牌，请前往项目主页提交 Issue");
      return;
    }
    if (titleEditingController.text.trim().isEmpty) {
      showTextOnSnackBar("请输入问题标题");
      return;
    }
    submitBtnController.update(WidgetState.disabled, true);
    final cpfeedback = GitHub(
      auth: const Authentication.withToken(CPFEEDBACK_KEY),
    );
    final issueBodyBuilder = StringBuffer();
    issueBodyBuilder
      ..writeln("## 描述")
      ..writeln(descEditingController.text)
      ..writeln("## 日志")
      ..writeln("```")
      ..writeln(logEditingController.text)
      ..writeln("```");

    final issue = IssueRequest(
      title: titleEditingController.text.trim(),
      body: issueBodyBuilder.toString(),
    );

    try {
      await cpfeedback.issues.create(
        RepositorySlug(
          AppSettings.projectOwner,
          AppSettings.projectRepo,
        ),
        issue,
      );

      if (mounted) showTextOnSnackBar("创建成功");
    } catch (err, trace) {
      if (mounted) showTextOnSnackBar(err.toString());
      LOGGER.e(err, stackTrace: trace);
    } finally {
      if (mounted) {
        submitBtnController.update(WidgetState.disabled, false);
      }
      cpfeedback.dispose();
    }
  }

  @override
  void initState() {
    super.initState();
    final logStrBuf = StringBuffer();
    for (final event in LOGGER_MEMORY.buffer) {
      for (var line in event.lines) {
        logStrBuf.writeln(line);
      }
    }
    logEditingController.text = logStrBuf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void onFocus(bool focused) {
      _hotkeysPaused = focused;
      HotkeysHelper.onFocusChanges(focused);
    }

    return Material(
      color: scheme.surface,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Row(
              children: [
                if (Platform.isAndroid) ...[
                  const SaltBackButton(),
                  const SizedBox(width: 8.0),
                ],
                Expanded(
                  child: Focus(
                    onFocusChange: onFocus,
                    child: TextField(
                      controller: titleEditingController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: "标题",
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: FilledButton(
                    statesController: submitBtnController,
                    onPressed: createIssue,
                    child: const Text("报告问题"),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Focus(
                onFocusChange: onFocus,
                child: TextField(
                  controller: descEditingController,
                  textAlignVertical: const TextAlignVertical(y: -1),
                  expands: true,
                  maxLines: null,
                  decoration: const InputDecoration(
                    hintText: "描述",
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Focus(
                onFocusChange: onFocus,
                child: TextField(
                  controller: logEditingController,
                  textAlignVertical: const TextAlignVertical(y: -1),
                  expands: true,
                  maxLines: null,
                  decoration: const InputDecoration(
                    hintText: "日志",
                    helperText: "你可以随意修改日志内容。",
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ),
            const Padding(padding: EdgeInsets.only(bottom: 96.0))
          ],
        ),
      ),
    );
  }
}
