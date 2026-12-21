import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../storage/http_sync_backend.dart';
import '../../storage/sync_coordinator.dart';
import '../theme/board_theme.dart';

/// Compact cloud status icon button shared by TopFloatingBar and BoardsGalleryScreen.
class CloudSyncStatusButton extends StatelessWidget {
  const CloudSyncStatusButton({
    super.key,
    required this.coordinator,
    required this.dark,
    required this.onPressed,
    this.compact = false,
  });

  final SyncCoordinator coordinator;
  final bool dark;
  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) {
        final (icon, color, tooltip) = switch (coordinator.status) {
          CloudSyncStatus.disabled => (
              Icons.cloud_off_outlined,
              BoardTheme.chromeMutedInk(dark),
              '五端云同步（未开启）',
            ),
          CloudSyncStatus.syncing => (
              Icons.cloud_sync_outlined,
              BoardTheme.accent(dark),
              '正在同步…',
            ),
          CloudSyncStatus.synced => (
              coordinator.wsConnected
                  ? Icons.cloud_done_outlined
                  : Icons.cloud_outlined,
              const Color(0xFF16A34A),
              coordinator.wsConnected
                  ? '五端实时已同步'
                  : '已同步（轮询模式）',
            ),
          CloudSyncStatus.offline => (
              Icons.cloud_off_rounded,
              const Color(0xFFF59E0B),
              '离线 · 待同步 ${coordinator.pendingCount} 项',
            ),
          CloudSyncStatus.error => (
              Icons.cloud_off_rounded,
              BoardTheme.dangerRed,
              '同步异常：${coordinator.lastError ?? '请检查连接'}',
            ),
        };
        return IconButton(
          tooltip: tooltip,
          visualDensity: VisualDensity.compact,
          constraints: compact
              ? const BoxConstraints.tightFor(width: 32, height: 32)
              : null,
          padding: compact ? EdgeInsets.zero : null,
          onPressed: onPressed,
          icon: Icon(icon, size: compact ? 18 : 20, color: color),
        );
      },
    );
  }
}

Future<void> showSyncDialog(
  BuildContext context,
  SyncCoordinator coordinator,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => _SyncDialog(coordinator: coordinator),
  );
}

class _SyncDialog extends StatefulWidget {
  const _SyncDialog({required this.coordinator});

  final SyncCoordinator coordinator;

  @override
  State<_SyncDialog> createState() => _SyncDialogState();
}

class _SyncDialogState extends State<_SyncDialog> {
  final TextEditingController _codeController = TextEditingController();
  late final TextEditingController _serverController;
  PairCodeInfo? _activeCode;
  bool _busy = false;
  String? _error;

  SyncCoordinator get _sync => widget.coordinator;

  @override
  void initState() {
    super.initState();
    _serverController = TextEditingController(text: _sync.serverUrl);
  }

  @override
  void dispose() {
    _codeController.dispose();
    _serverController.dispose();
    super.dispose();
  }

  Future<void> _createSpace() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await _sync.enableAndCreateSpace(
        serverUrl: _serverController.text.trim(),
      );
      if (mounted) {
        setState(() => _activeCode = info);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '开启失败：$e');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _joinSpace() async {
    final code = _codeController.text.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      setState(() => _error = '请输入 6 位数字配对码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _sync.joinSpace(
        code,
        serverUrl: _serverController.text.trim(),
      );
      if (mounted) {
        _codeController.clear();
      }
    } on SyncHttpException catch (e) {
      if (mounted) {
        setState(() => _error = e.statusCode == 404 ? '配对码无效或已过期' : e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '加入失败：$e');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _generateCode() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await _sync.generateNewPairCode();
      if (mounted) {
        setState(() => _activeCode = info);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '生成配对码失败：$e');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _disconnect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _sync.disconnect();
      if (mounted) {
        setState(() => _activeCode = null);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  static String _formatSyncTime(int? epochMs) {
    if (epochMs == null) return '尚未同步';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _sync,
      builder: (context, _) {
        final connected = _sync.enabled;
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.cloud_sync_rounded, size: 22),
              SizedBox(width: 8),
              Text('五端实时云同步'),
            ],
          ),
          content: SizedBox(
            width: 340,
            child: SingleChildScrollView(
              child: connected ? _buildConnected() : _buildDisconnected(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDisconnected() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '默认 100% 本地优先。开启后可通过 6 位配对码让 iPad、iPhone、Android、macOS 与 Windows 实时同步白板，图片自动去重上传。',
          style: TextStyle(fontSize: 13, height: 1.45, color: Color(0xFF5A5D66)),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _createSpace,
          style: FilledButton.styleFrom(
            backgroundColor: BoardTheme.accentBlue,
            foregroundColor: Colors.white,
          ),
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.add_link_rounded, size: 18),
          label: const Text('开启五端云同步（创建新空间）'),
        ),
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 14),
        const Text(
          '已在其他设备开启？输入 6 位配对码加入：',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _codeController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  hintText: '6 位数字配对码',
                  counterText: '',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _busy ? null : _joinSpace(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: _busy ? null : _joinSpace,
              child: const Text('加入'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 6),
          title: const Text(
            '高级：同步服务器地址',
            style: TextStyle(fontSize: 12, color: Color(0xFF6E6E73)),
          ),
          children: [
            TextField(
              controller: _serverController,
              style: const TextStyle(fontSize: 12.5),
              decoration: const InputDecoration(
                isDense: true,
                border: OutlineInputBorder(),
                hintText: defaultSyncServerUrl,
              ),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: const TextStyle(fontSize: 12.5, color: BoardTheme.dangerRed),
          ),
        ],
      ],
    );
  }

  Widget _buildConnected() {
    final (label, color) = switch (_sync.status) {
      CloudSyncStatus.synced => ('已同步', const Color(0xFF16A34A)),
      CloudSyncStatus.syncing => ('同步中…', BoardTheme.accentBlue),
      CloudSyncStatus.offline => ('离线队列', const Color(0xFFF59E0B)),
      CloudSyncStatus.error => ('同步异常', BoardTheme.dangerRed),
      CloudSyncStatus.disabled => ('未开启', const Color(0xFF6E6E73)),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.25)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _sync.wsConnected ? '实时通道已连接' : '轮询兜底中',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF6E6E73),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '上次同步：${_formatSyncTime(_sync.lastSyncedAtMs)} · 待推 ${_sync.pendingCount} 项',
                style: const TextStyle(fontSize: 12, color: Color(0xFF5A5D66)),
              ),
              if (_sync.lastError != null) ...[
                const SizedBox(height: 4),
                Text(
                  _sync.lastError!,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: BoardTheme.dangerRed,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_activeCode != null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F5F8),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '配对码（10 分钟内有效，可配对多端）',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF6E6E73)),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        _activeCode!.code,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 6,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '复制配对码',
                  onPressed: () {
                    unawaited(Clipboard.setData(
                      ClipboardData(text: _activeCode!.code),
                    ));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制配对码')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 20),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => unawaited(_sync.syncNow()),
              style: FilledButton.styleFrom(
                backgroundColor: BoardTheme.accentBlue,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.sync_rounded, size: 17),
              label: const Text('立即同步'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _generateCode,
              icon: const Icon(Icons.qr_code_2_rounded, size: 17),
              label: const Text('生成配对码'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(height: 1),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                '断开仅清除同步凭据，本地白板完整保留。',
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
              ),
            ),
            TextButton(
              onPressed: _busy ? null : _disconnect,
              style: TextButton.styleFrom(foregroundColor: BoardTheme.dangerRed),
              child: const Text('断开'),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Text(
            _error!,
            style: const TextStyle(fontSize: 12, color: BoardTheme.dangerRed),
          ),
        ],
      ],
    );
  }
}
