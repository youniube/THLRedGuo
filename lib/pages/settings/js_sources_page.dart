import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'package:THLRedLook/utils/theme/app_colors.dart';
import 'package:THLRedLook/core/bridge/core_bridge.dart';
import 'package:THLRedLook/core/js/js_source_models.dart';
import 'package:THLRedLook/core/js/js_source_subscription.dart';
import 'package:THLRedLook/core/js/js_source_service.dart';
import 'package:THLRedLook/core/store/local_store.dart';
import 'package:THLRedLook/utils/privacy/privacy_vault_controller.dart';
import 'package:THLRedLook/utils/theme/app_gradients.dart';
import 'package:THLRedLook/utils/theme/app_shadows.dart';
import 'package:THLRedLook/views/privacy/vault_password_dialog.dart';
import 'package:THLRedLook/views/privacy/vault_password_setup_dialog.dart';

class JsSourcesPage extends StatefulWidget {
  const JsSourcesPage({
    super.key,
    required this.repository,
    required this.store,
    this.service,
    this.openNetworkImport = false,
  });

  final AppRepository repository;
  final LocalStore store;
  final JsSourceService? service;
  final bool openNetworkImport;

  @override
  State<JsSourcesPage> createState() => _JsSourcesPageState();
}

class _JsSourcesPageState extends State<JsSourcesPage> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _scriptController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();

  late final JsSourceService _service =
      widget.service ??
      JsSourceService.current ??
      JsSourceService(widget.repository);

  @override
  void initState() {
    super.initState();
    _service.addListener(_refreshService);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await _service.loadSubscriptions();
        if (mounted && widget.openNetworkImport) await _showUrlImportDialog();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('读取合集订阅失败：$error')));
        }
      }
    });
  }

  void _refreshService() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service.removeListener(_refreshService);
    _nameController.dispose();
    _scriptController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<bool> _verifyPrivateSourceIfNeeded(
    JsSourceMeta meta, {
    required String title,
    required String hint,
  }) async {
    if (!widget.store.isPrivateSource(meta.id)) return true;
    final vaultController = PrivacyVaultController(widget.store.preferences);
    try {
      if (!vaultController.hasPassword) {
        return await VaultPasswordSetupDialog.show(
          context,
          controller: vaultController,
        );
      }
      return await VaultPasswordDialog.show(
        context,
        controller: vaultController,
        title: title,
        hint: hint,
      );
    } finally {
      vaultController.dispose();
    }
  }

  Future<void> _handleSwitchSource(JsSourceMeta meta) async {
    final verified = await _verifyPrivateSourceIfNeeded(
      meta,
      title: '切换至隐私数据源',
      hint: '请输入隐私密码进行切换',
    );
    if (!verified || !mounted) return;
    if (widget.store.isPrivateSource(meta.id)) {
      widget.store.markPrivateSourceUnlocked(meta.id);
    }
    if (widget.store.allowsSource(meta.id)) {
      try {
        await widget.store.setSource(meta.id);
      } catch (_) {}
    }
    final success = await _service.switchSource(meta.id);
    if (!mounted) return;
    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.store.isPrivateSource(meta.id)
                ? '已验证并激活隐私数据源：${meta.name} (${meta.id}.js)'
                : '已激活数据源插件：${meta.name} (${meta.id}.js)',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('切换至数据源 ${meta.name} 失败'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _handleReload() async {
    await _service.reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已重新加载并扫描本地 JS 数据源'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showUpdateResult(JsSourceUpdateResult result) {
    if (!mounted) return;
    final message = !result.success
        ? '${result.name} 更新失败：${result.error}'
        : result.changed
        ? '${result.name} 已更新'
        : '${result.name} 已是最新，更新链接已保存';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _updateSource(JsSourceMeta source) async {
    _showUpdateResult(await _service.updateSource(source.id));
  }

  Future<void> _updateAll() async {
    if (!_service.hasSubscriptions) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先导入网络合集订阅，或为插件设置更新链接')));
      return;
    }
    final results = await _service.updateAll();
    if (!mounted) return;
    final added = results.where((item) => item.success && item.added).length;
    final updated = results
        .where((item) => item.success && item.changed && !item.added)
        .length;
    final unchanged = results
        .where((item) => item.success && !item.changed)
        .length;
    final failed = results.where((item) => !item.success).toList();
    final summary =
        '${added > 0 ? "新增 $added 个，" : ""}更新 $updated 个，已是最新 $unchanged 个，失败 ${failed.length} 个';
    if (failed.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('订阅更新完成：$summary')));
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('订阅更新结果'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(summary),
            for (final failure in failed)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('${failure.name}：${failure.error}'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> _showImportDialog() async {
    _nameController.text = 'custom_source.js';
    _scriptController.clear();

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('导入 JS 数据源插件'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '支持 ECMAScript 标准插件。每个 JS 运行在独立沙箱中，拥有私有存储与隔离网络连接。',
                    style: TextStyle(fontSize: 12, color: AppColors.grey),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: '文件名 (需以 .js 结尾)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _scriptController,
                    maxLines: 10,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'JavaScript 源码',
                      hintText:
                          'const meta = { id: "my_source", name: "我的源", ... };\n\nfunction getCategories() { ... }',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.hongguoRed,
              ),
              onPressed: () {
                if (_nameController.text.trim().isEmpty ||
                    _scriptController.text.trim().isEmpty) {
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('验证并导入'),
            ),
          ],
        );
      },
    );

    if (result == true && mounted) {
      final fileName = _nameController.text.trim();
      final script = _scriptController.text;
      final ok = await _service.importScript(script, fileName);
      if (!mounted) return;
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('成功导入并装载 JS 数据源插件：$fileName'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('导入失败，请检查 JS 源码是否符合规范且包含 meta 元数据'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _pickAndImportFile() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['js'],
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      final script = utf8.decode(bytes);

      if (script.trim().isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('所选 JS 文件内容为空'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final fileName = file.name.endsWith('.js')
          ? file.name
          : '${file.name}.js';
      final ok = await _service.importScript(script, fileName);
      if (!mounted) return;
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('成功导入外部插件：$fileName'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('导入失败，请检查 JS 源码是否符合规范且包含 meta 元数据'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('选取文件异常: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showUrlImportDialog({JsSourceMeta? target}) async {
    final controller = _urlController..text = target?.sourceUrl ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(target == null ? '网络订阅导入' : '${target.name}的更新链接'),
          scrollable: true,
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  target == null
                      ? '支持单个 JS 脚本直链或多源 JSON 合集清单。合集地址会自动保存，刷新订阅可获取新增源和脚本更新。'
                      : '填写此插件的 JS 直链，保存时会拉取更新并核对源 ID。旧版导入的插件需先补填一次链接。',
                  style: const TextStyle(fontSize: 12, color: AppColors.grey),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: target == null ? '合集清单或 JS 脚本 URL' : 'JS 脚本 URL',
                    hintText: target == null
                        ? 'https://example.com/sources.json'
                        : 'https://example.com/source.js',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.hongguoRed,
              ),
              onPressed: () {
                final url = controller.text.trim();
                if (url.isNotEmpty) {
                  Navigator.pop(ctx, url);
                }
              },
              child: Text(target == null ? '拉取并导入' : '保存并更新'),
            ),
          ],
        );
      },
    );

    if (result != null && result.isNotEmpty && mounted) {
      if (target != null) {
        _showUpdateResult(await _service.updateSource(target.id, url: result));
        return;
      }
      final ok = await _service.importFromUrl(result);
      if (!mounted) return;
      if (ok) {
        final subscription = _service.lastSubscriptionImport;
        if (subscription != null) {
          await _showSubscriptionResult(subscription);
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('成功从网络拉取并装载 JS 数据源插件'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _service.lastError.isNotEmpty
                  ? _service.lastError
                  : '网络导入失败，请检查链接、合集清单或 JS 脚本内容',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _showSubscriptionResult(
    JsSubscriptionImportResult result,
  ) async {
    final added = result.results
        .where((item) => item.success && item.added)
        .length;
    final updated = result.results
        .where((item) => item.success && item.changed && !item.added)
        .length;
    final unchanged = result.results
        .where((item) => item.success && !item.changed)
        .length;
    final failed = result.results.where((item) => !item.success).length;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${result.subscription.name} · 订阅结果'),
        scrollable: true,
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('合集地址已保存，可在数据源管理页刷新订阅。'),
              const SizedBox(height: 8),
              Text('新增 $added 个，更新 $updated 个，已是最新 $unchanged 个，失败 $failed 个'),
              for (final item in result.results)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    '${item.name}：${!item.success
                        ? item.error
                        : item.added
                        ? "已新增"
                        : item.changed
                        ? "已更新"
                        : "已是最新"}',
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshSubscription(JsSourceSubscription subscription) async {
    final result = await _service.refreshSubscription(subscription);
    if (!mounted) return;
    if (result != null) {
      await _showSubscriptionResult(result);
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('合集刷新失败：${_service.lastError}')));
    }
  }

  Future<void> _removeSubscription(JsSourceSubscription subscription) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除合集订阅'),
        content: Text('移除「${subscription.name}」的合集订阅地址？已导入的源和单源更新链接会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final removed = await _service.removeSubscription(subscription.url);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(removed ? '已移除合集订阅' : _service.lastError)),
    );
  }

  Widget _buildSubscriptionCard(JsSourceSubscription subscription) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subscription.name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            '${subscription.sources.length} 个源',
            style: const TextStyle(color: AppColors.grey),
          ),
          const SizedBox(height: 4),
          Text(
            subscription.url,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.grey),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                key: ValueKey('refresh-subscription-${subscription.url}'),
                onPressed: _service.loading
                    ? null
                    : () => _refreshSubscription(subscription),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('刷新合集'),
              ),
              TextButton.icon(
                key: ValueKey('remove-subscription-${subscription.url}'),
                onPressed: _service.loading
                    ? null
                    : () => _removeSubscription(subscription),
                icon: const Icon(Icons.link_off_rounded, size: 18),
                label: const Text('移除订阅'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _confirmDeleteSource(JsSourceMeta meta) async {
    final verified = await _verifyPrivateSourceIfNeeded(
      meta,
      title: '验证隐私数据源密码',
      hint: '请输入隐私密码以删除隐私数据源',
    );
    if (!verified || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppColors.hongguoRed),
            SizedBox(width: 8),
            Text('删除数据源'),
          ],
        ),
        content: Text(
          '确定要删除数据源「${meta.name}」(${meta.id}.js) 吗？\n删除后本地脚本文件将被移除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.hongguoRed,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final ok = await _service.removeSource(meta.id);
      if (!mounted) return;
      if (ok) {
        if (widget.store.source == meta.id) {
          final nextSource = _service.activeSourceId.isNotEmpty
              ? _service.activeSourceId
              : (widget.store.sources.isNotEmpty
                    ? widget.store.sources.first.id
                    : 'hongguo');
          try {
            await widget.store.setSource(nextSource);
          } catch (_) {}
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已成功删除数据源：${meta.name}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('删除数据源 ${meta.name} 失败'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _confirmClearAllSources() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.delete_forever_rounded, color: AppColors.hongguoRed),
            SizedBox(width: 8),
            Text('清空外部数据源'),
          ],
        ),
        content: const Text('确定要清空外部数据源和合集订阅地址吗？\n内置的官方免费短剧会保留，外部插件需重新导入。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.hongguoRed,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('全部清空'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await _service.clearAll();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('清空外部数据源失败：$error')));
        }
        return;
      }
      if (!mounted) return;
      try {
        await widget.store.setSource('hongguo');
      } catch (_) {}
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已清空外部数据源和合集订阅，官方免费短剧已保留'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('JS 数据源插件管理'),
        actions: [
          IconButton(
            key: const ValueKey('update-all-js-sources'),
            tooltip: '更新全部订阅',
            icon: _service.updatingAll
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: _service.loading ? null : _updateAll,
          ),
          PopupMenuButton<String>(
            key: const ValueKey('js-sources-more-actions'),
            tooltip: '更多操作',
            enabled: !_service.loading,
            icon: const Icon(Icons.more_vert_rounded),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            color: isDark
                ? AppColors.darkSurfaceElevated
                : AppColors.lightSurface,
            elevation: 4,
            onSelected: (action) {
              switch (action) {
                case 'url':
                  _showUrlImportDialog();
                  break;
                case 'file':
                  _pickAndImportFile();
                  break;
                case 'code':
                  _showImportDialog();
                  break;
                case 'clear_all':
                  _confirmClearAllSources();
                  break;
                case 'update_all':
                  _updateAll();
                  break;
                case 'reload':
                  _handleReload();
                  break;
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem<String>(
                value: 'update_all',
                child: Row(
                  children: [
                    Icon(Icons.system_update_alt_rounded, size: 20),
                    SizedBox(width: 12),
                    Text('更新全部订阅'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'reload',
                child: Row(
                  children: [
                    Icon(Icons.folder_open_rounded, size: 20),
                    SizedBox(width: 12),
                    Text('重新扫描本地插件'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: 'url',
                child: Row(
                  children: [
                    Icon(Icons.link_rounded, size: 20),
                    SizedBox(width: 12),
                    Text('网络订阅导入'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'file',
                child: Row(
                  children: [
                    Icon(Icons.file_open_rounded, size: 20),
                    SizedBox(width: 12),
                    Text('从外部文件选取插件'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'code',
                child: Row(
                  children: [
                    Icon(Icons.code_rounded, size: 20),
                    SizedBox(width: 12),
                    Text('粘贴插件源码导入'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: 'clear_all',
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_forever_rounded,
                      size: 20,
                      color: AppColors.hongguoRed,
                    ),
                    SizedBox(width: 12),
                    Text(
                      '清空外部数据源',
                      style: TextStyle(color: AppColors.hongguoRed),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Builder(
        builder: (context) {
          final sources = _service.sources;
          final activeId = _service.activeSourceId;

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_service.loading) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(
                  _service.updatingSourceId.isNotEmpty
                      ? '正在更新：${sources.where((source) => source.id == _service.updatingSourceId).firstOrNull?.name ?? "插件"}'
                      : _service.updatingSubscriptionUrl.isNotEmpty
                      ? '正在刷新合集：${_service.subscriptions.where((item) => item.url == _service.updatingSubscriptionUrl).firstOrNull?.name ?? "网络订阅"}'
                      : '正在处理订阅或插件…',
                ),
                const SizedBox(height: 12),
              ],
              // 架构说明卡片
              Container(
                decoration: BoxDecoration(
                  gradient: isDark ? AppGradients.surfaceCard : null,
                  color: isDark ? null : AppColors.greyLight,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isDark
                        ? AppColors.white15
                        : AppColors.lightBorder,
                    width: 0.8,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: AppColors.accentSubtle12,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.hub_rounded,
                              color: AppColors.hongguoRed,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '数据源运行环境',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: AppColors.hongguoRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        '所有站源均已解耦为标准 JavaScript 插件。各插件在原生隔离上下文中运行，网络请求、加密解密、DOM 解析互不干扰，单源异常不会影响整个应用。切换数据源即切换执行的 JS 插件。',
                        style: TextStyle(fontSize: 13, height: 1.5),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              if (_service.subscriptions.isNotEmpty) ...[
                Text(
                  '网络合集订阅 (${_service.subscriptions.length})',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                for (final subscription in _service.subscriptions)
                  _buildSubscriptionCard(subscription),
                const SizedBox(height: 6),
              ],
              Text(
                '已装载的 JS 数据源 (${sources.length})',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: isDark ? AppColors.white : AppColors.darkBackground,
                ),
              ),
              const SizedBox(height: 12),

              if (sources.isEmpty)
                Container(
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.darkSurface : AppColors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.greyLight,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 36,
                      horizontal: 20,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.darkSurfaceHighest
                                : AppColors.lightSurfaceHigh,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.extension_off_rounded,
                            size: 40,
                            color: AppColors.grey,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '当前未导入任何数据源插件',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          '软件内置官方免费短剧，其他数据源可通过网络合集订阅、JS 直链或本地文件导入。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.grey,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 24),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          alignment: WrapAlignment.center,
                          children: [
                            FilledButton.icon(
                              key: const ValueKey(
                                'btn-network-subscription-import',
                              ),
                              onPressed: _service.loading
                                  ? null
                                  : () => _showUrlImportDialog(),
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: const Text('网络订阅导入'),
                            ),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.hongguoRed,
                                shape: const StadiumBorder(),
                              ),
                              onPressed: _pickAndImportFile,
                              icon: const Icon(
                                Icons.file_open_rounded,
                                size: 18,
                              ),
                              label: const Text('选择外部 .js 插件'),
                            ),
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                shape: const StadiumBorder(),
                              ),
                              onPressed: _showUrlImportDialog,
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: const Text('网络链接订阅'),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                shape: const StadiumBorder(),
                              ),
                              onPressed: _showImportDialog,
                              icon: const Icon(Icons.code_rounded, size: 18),
                              label: const Text('粘贴插件源码'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                )
              else
                ...sources.map((meta) {
                  final isActive = meta.id == activeId;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 12),
                    elevation: 0,
                    color: isActive
                        ? AppColors.accentSubtle12
                        : (isDark ? AppColors.darkSurface : AppColors.white),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(
                        color: isActive
                            ? AppColors.hongguoRed
                            : (isDark
                                  ? AppColors.darkBorder
                                  : AppColors.greyLight),
                        width: isActive ? 1.5 : 0.8,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: _service.loading
                          ? null
                          : () => _handleSwitchSource(meta),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    gradient: isActive
                                        ? AppGradients.primary
                                        : null,
                                    color: isActive
                                        ? null
                                        : (isDark
                                              ? AppColors.darkSurfaceHighest
                                              : AppColors.lightSurfaceHighest),
                                    shape: BoxShape.circle,
                                    boxShadow: isActive
                                        ? AppShadows.pillGlow
                                        : null,
                                  ),
                                  child: Icon(
                                    Icons.javascript_rounded,
                                    color: isActive
                                        ? AppColors.white
                                        : AppColors.hongguoRed,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            meta.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 16,
                                              color: isActive
                                                  ? AppColors.hongguoRed
                                                  : null,
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? AppColors.darkSurfaceHighest
                                                  : AppColors.greyLight,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'v${meta.version}',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          if (widget.store.isPrivateSource(
                                            meta.id,
                                          ))
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: AppColors.accentSubtle12,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.lock_rounded,
                                                    size: 11,
                                                    color: AppColors.hongguoRed,
                                                  ),
                                                  SizedBox(width: 2),
                                                  Text(
                                                    '隐私',
                                                    style: TextStyle(
                                                      color:
                                                          AppColors.hongguoRed,
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 2,
                                        children: [
                                          Text(
                                            '文件: ${meta.fileName.isNotEmpty ? meta.fileName : "${meta.id}.js"}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.grey,
                                            ),
                                          ),
                                          Text(
                                            '作者: ${meta.author.isNotEmpty ? meta.author : "内置"}',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppColors.grey,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isActive)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        decoration: BoxDecoration(
                                          gradient: AppGradients.primary,
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                          boxShadow: AppShadows.pillGlow,
                                        ),
                                        child: const Text(
                                          '当前激活',
                                          style: TextStyle(
                                            color: AppColors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      )
                                    else
                                      TextButton(
                                        onPressed: _service.loading
                                            ? null
                                            : () => _handleSwitchSource(meta),
                                        child: const Text(
                                          '激活',
                                          style: TextStyle(
                                            color: AppColors.hongguoRed,
                                          ),
                                        ),
                                      ),
                                    const SizedBox(width: 4),
                                    if (!_service.isBuiltinSource(meta.id))
                                      IconButton(
                                        key: ValueKey(
                                          'delete-source-${meta.id}',
                                        ),
                                        tooltip: '删除数据源',
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 20,
                                          color: AppColors.grey,
                                        ),
                                        onPressed: _service.loading
                                            ? null
                                            : () => _confirmDeleteSource(meta),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            if (meta.description.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                meta.description,
                                style: const TextStyle(
                                  fontSize: 13,
                                  height: 1.4,
                                ),
                              ),
                            ],
                            if (meta.features.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: meta.features.map((feat) {
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.accentSubtle12,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      feat,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.hongguoRed,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                if (meta.sourceUrl.isNotEmpty)
                                  OutlinedButton.icon(
                                    key: ValueKey('update-source-${meta.id}'),
                                    onPressed: _service.loading
                                        ? null
                                        : () => _updateSource(meta),
                                    icon: _service.updatingSourceId == meta.id
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.refresh_rounded,
                                            size: 18,
                                          ),
                                    label: const Text('更新'),
                                  ),
                                TextButton.icon(
                                  key: ValueKey('source-url-${meta.id}'),
                                  onPressed: _service.loading
                                      ? null
                                      : () =>
                                            _showUrlImportDialog(target: meta),
                                  icon: const Icon(
                                    Icons.link_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    meta.sourceUrl.isEmpty
                                        ? '设置更新链接'
                                        : '修改更新链接',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
            ],
          );
        },
      ),
    );
  }
}
