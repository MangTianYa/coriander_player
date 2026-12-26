import 'dart:async';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/signal_path_view.dart';
import 'package:coriander_player/page/settings_page/other_settings.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/usb_exclusive_bridge.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// USB 独占模式二级设置页：设备信息、传输状态、独占开关、
/// 输出格式与信号路径（独占模式数字音量 / 音量方式）。
class UsbExclusiveSettingsPage extends StatefulWidget {
  const UsbExclusiveSettingsPage({super.key});

  @override
  State<UsbExclusiveSettingsPage> createState() =>
      _UsbExclusiveSettingsPageState();
}

class _UsbExclusiveSettingsPageState extends State<UsbExclusiveSettingsPage> {
  final playbackService = PlayService.instance.playbackService;
  final bridge = UsbExclusiveBridge.instance;

  bool _busy = false;
  UsbBridgeStatus _status = UsbBridgeStatus.empty;
  UsbTransportStats? _stats;
  double? _minBufferedMs;
  Timer? _statsTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _pollStats();
    _statsTimer = Timer.periodic(
      const Duration(milliseconds: 300),
      (_) => _pollStats(),
    );
    playbackService.usbDevicesRevision.addListener(_refresh);
    playbackService.exclusiveMode.addListener(_onPlaybackChanged);
    playbackService.usbStatus.addListener(_onPlaybackChanged);
    playbackService.addListener(_onPlaybackChanged);
  }

  @override
  void dispose() {
    _statsTimer?.cancel();
    playbackService.usbDevicesRevision.removeListener(_refresh);
    playbackService.exclusiveMode.removeListener(_onPlaybackChanged);
    playbackService.usbStatus.removeListener(_onPlaybackChanged);
    playbackService.removeListener(_onPlaybackChanged);
    super.dispose();
  }

  void _onPlaybackChanged() {
    if (!mounted) return;
    setState(() {});
    _pollStats();
  }

  Future<void> _refresh() async {
    final st = await bridge.status();
    if (!mounted) return;
    setState(() {
      _status = st;
      _minBufferedMs = null;
    });
    _pollStats();
  }

  void _pollStats() {
    if (!mounted) return;
    final stats = playbackService.usbTransportStats;
    double? minMs = _minBufferedMs;
    if (stats == null) {
      minMs = null;
    } else if (stats.state == kUsbStateRunning && stats.rate > 0) {
      final ms = stats.bufferedMs;
      if (ms > 0) {
        minMs = minMs == null ? ms : (ms < minMs ? ms : minMs);
      }
    }
    if (stats != _stats || minMs != _minBufferedMs) {
      setState(() {
        _stats = stats;
        _minBufferedMs = minMs;
      });
    }
  }

  Future<bool?> _confirmEnable() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("开启 USB 独占输出"),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("• 独占期间本应用会接管 USB DAC，系统提示音与其它 App 的声音将从手机扬声器发出。"),
              SizedBox(height: 8.0),
              Text(
                  "• 音量默认使用数字音量（解码端软件增益，兼容所有 DAC）；可在下方「独占模式数字音量」关闭，改用 DAC 硬件音量（保持位完美）。"),
              SizedBox(height: 8.0),
              Text("• 暂停时保持 DAC 占用并输出静音；曲末切歌会自动按新格式重新协商；拔出 DAC 时自动切回共享输出继续播放。"),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("开启"),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(bool value) async {
    if (_busy) return;
    if (value) {
      final confirmed = await _confirmEnable();
      if (confirmed != true) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await playbackService.useExclusiveMode(value);
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showExclusiveInfo() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("关于 USB 独占输出"),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                  "• USB 独占输出会接管 USB DAC，绕过系统音频栈，按源文件的采样率与位深直接发送 PCM（不重混、不重采样）。"),
              SizedBox(height: 8.0),
              Text(
                  "• 输出采样率 / 输出位深度当前为自适应：自动与 DAC 协商当前曲目的源采样率与位深，并在曲目格式变化时重新协商。"),
              SizedBox(height: 8.0),
              Text("• 独占期间系统提示音与其它 App 的声音将从手机扬声器发出；暂停时保持 DAC 占用并输出静音。"),
              SizedBox(height: 8.0),
              Text("• 拔出 DAC 时自动切回共享输出继续播放；再次连接后可重新开启独占。"),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("知道了"),
          ),
        ],
      ),
    );
  }

  void _showAdaptiveInfo(String title, String content) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("知道了"),
          ),
        ],
      ),
    );
  }

  String _deviceName(UsbExclusiveStatus? usb) {
    if (usb != null && usb.dacName.isNotEmpty) return usb.dacName;
    if (_status.name.isNotEmpty) return _status.name;
    if (bridge.name.isNotEmpty) return bridge.name;
    return "USB DAC";
  }

  String _usbIdLabel() {
    final vid = _status.vid != 0 ? _status.vid : bridge.vid;
    final pid = _status.pid != 0 ? _status.pid : bridge.pid;
    if (vid == 0 && pid == 0) return "等待连接";
    return "0x${vid.toRadixString(16).padLeft(4, "0")}:0x${pid.toRadixString(16).padLeft(4, "0")}";
  }

  String _volumeModeLabel(bool exclusive, UsbExclusiveStatus? usb) {
    if (!exclusive) return "自动（开启后生效）";
    if (playbackService.usbUsesDigitalVolume) {
      if (usb != null && usb.rate > 0 && !usb.hasHwVolume) {
        return "数字音量（DAC 无硬件音量）";
      }
      return "数字音量";
    }
    if (usb != null && usb.isDsdPassthrough && !usb.hasHwVolume) {
      return "DSD 直通（固定音量）";
    }
    return "DAC 硬件音量";
  }

  String _transportStateLabel(bool exclusive) {
    final stats = _stats;
    if (!exclusive || stats == null) return "待机";
    switch (stats.state) {
      case kUsbStateRunning:
        return "播放中";
      case kUsbStatePaused:
        return "已暂停";
      case kUsbStateReady:
        return "就绪";
      case kUsbStateError:
        return "错误";
      default:
        return "待机";
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final exclusive = playbackService.exclusiveMode.value;
    final usb = playbackService.usbStatus.value;
    final connected = _status.connected || exclusive;

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) => ColoredBox(
        color: backgroundAwareColor(scheme.surface),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 4.0),
              child: Row(
                children: [
                  const MochiBackButton(),
                  const SizedBox(width: 12.0),
                  Expanded(
                    child: Text(
                      "USB 独占模式",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 22.0,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  MochiIconButton(
                    tooltip: "刷新设备状态",
                    icon: Symbols.refresh,
                    circle: true,
                    size: 42.0,
                    iconSize: 22.0,
                    onPressed: _busy ? null : _refresh,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(
                  top: 4.0,
                  bottom: 168.0 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  _buildDeviceCard(context, exclusive, usb, connected),
                  _buildTransportCard(context, exclusive),
                  _buildSwitchCard(context, exclusive),
                  const _SectionLabel("输出格式"),
                  MochiSection(
                    children: [
                      _OptionTile(
                        title: "输出采样率",
                        value: "自适应",
                        onTap: () => _showAdaptiveInfo(
                          "输出采样率",
                          "自适应：按当前曲目的源采样率与 DAC 协商输出，不做重采样；"
                              "切歌导致采样率变化时会自动重新协商并切换 DAC 时钟。",
                        ),
                      ),
                      _OptionTile(
                        title: "输出位深度",
                        value: "自适应",
                        onTap: () => _showAdaptiveInfo(
                          "输出位深度",
                          "自适应：按源文件的原始位深（16 / 24 / 32 bit）与 DAC 协商直通，"
                              "不做位深转换，保持位完美输出。",
                        ),
                      ),
                    ],
                  ),
                  const _SectionLabel("DSD"),
                  MochiSection(
                    children: [
                      _DropdownTile<UsbDsdMode>(
                        title: "DSD 输出",
                        subtitle: "所有 DAC 共用这些设置，开启 USB 独占并授权 DAC 后生效",
                        valueLabel: playbackService.usbDsdMode.label,
                        currentValue: playbackService.usbDsdMode,
                        items: [
                          for (final m in UsbDsdMode.values)
                            (value: m, label: m.label),
                        ],
                        onSelected: (m) => playbackService.setUsbDsdMode(m),
                      ),
                      _DropdownTile<int>(
                        title: "目标 DSD 倍率",
                        subtitle:
                            "DoP 和 Native DSD 按文件原始倍率直通；若指定倍率不匹配或超出上限则自动转为 PCM",
                        valueLabel: usbDsdRateLabel(
                          playbackService.usbDsdTargetRate,
                          unlimitedText: "自适应",
                        ),
                        currentValue: playbackService.usbDsdTargetRate,
                        items: const [
                          (value: 0, label: "自适应"),
                          (value: 64, label: "DSD64"),
                          (value: 128, label: "DSD128"),
                          (value: 256, label: "DSD256"),
                          (value: 512, label: "DSD512"),
                        ],
                        onSelected: (v) =>
                            playbackService.setUsbDsdTargetRate(v),
                      ),
                      _DropdownTile<int>(
                        title: "DoP 输出上限",
                        valueLabel: usbDsdRateLabel(
                          playbackService.usbDopMaxRate,
                          unlimitedText: "不限制",
                        ),
                        currentValue: playbackService.usbDopMaxRate,
                        items: const [
                          (value: 0, label: "不限制"),
                          (value: 64, label: "DSD64"),
                          (value: 128, label: "DSD128"),
                          (value: 256, label: "DSD256"),
                        ],
                        onSelected: (v) => playbackService.setUsbDopMaxRate(v),
                      ),
                      _DropdownTile<int>(
                        title: "Native DSD 输出上限",
                        valueLabel: usbDsdRateLabel(
                          playbackService.usbNativeDsdMaxRate,
                          unlimitedText: "不限制",
                        ),
                        currentValue: playbackService.usbNativeDsdMaxRate,
                        items: const [
                          (value: 0, label: "不限制"),
                          (value: 64, label: "DSD64"),
                          (value: 128, label: "DSD128"),
                          (value: 256, label: "DSD256"),
                          (value: 512, label: "DSD512"),
                        ],
                        onSelected: (v) =>
                            playbackService.setUsbNativeDsdMaxRate(v),
                      ),
                      _DropdownTile<int>(
                        title: "DSD 起始静音",
                        subtitle: "若曲目开头被截断，可延长等待 DAC 锁定的时间。下次输出 DSD 时生效",
                        valueLabel: "${playbackService.usbDsdSilenceMs} ms",
                        currentValue: playbackService.usbDsdSilenceMs,
                        items: const [
                          (value: 0, label: "0 ms"),
                          (value: 40, label: "40 ms"),
                          (value: 80, label: "80 ms"),
                          (value: 150, label: "150 ms"),
                          (value: 300, label: "300 ms"),
                          (value: 500, label: "500 ms"),
                        ],
                        onSelected: (v) =>
                            playbackService.setUsbDsdSilenceMs(v),
                      ),
                    ],
                  ),
                  const _SectionLabel("信号路径"),
                  MochiSection(
                    children: [
                      const UsbDigitalVolumeControl(),
                      _InfoTile(
                        title: "音量方式",
                        value: _volumeModeLabel(exclusive, usb),
                      ),
                      _OptionTile(
                        title: "查看完整信号路径",
                        value: "详情",
                        onTap: () => showSignalPathSheet(context),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceCard(
    BuildContext context,
    bool exclusive,
    UsbExclusiveStatus? usb,
    bool connected,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final dotColor = exclusive
        ? const Color(0xFF34C759)
        : connected
            ? const Color(0xFFFFB020)
            : scheme.onSurfaceVariant.withValues(alpha: 0.5);
    final statusLabel = exclusive
        ? "已接管"
        : connected
            ? "已连接"
            : "等待连接";
    final deviceName = connected ? _deviceName(usb) : "未识别 USB 设备";
    final String subtitle;
    if (!connected) {
      subtitle = "连接 DAC 后显示设备信息";
    } else if (exclusive) {
      subtitle = (usb != null && usb.rate > 0)
          ? (usb.isDsdPassthrough
              ? "正在使用 ${usb.formatLabel} 直通输出"
              : "正在使用 ${usb.rateLabel} / ${usb.bitDepth} bit 直通输出")
          : "已接管 USB DAC，开始播放时按源采样率/位深直通";
    } else {
      subtitle = "已检测到 USB DAC，开启独占输出后按源采样率/位深直通";
    }
    final linkLabel = exclusive ? "已接管" : (connected ? "未接管" : "未连接");
    final formatLabel = (usb != null && usb.rate > 0) ? usb.rateLabel : "待协商";
    final depthLabel = (usb != null && usb.rate > 0)
        ? (usb.isDsdPassthrough
            ? usbDsdWireLabel(usb.dsdWireMode)
            : "${usb.bitDepth} bit")
        : "待协商";
    final usbIdLabel = connected ? _usbIdLabel() : "等待连接";

    return MochiSection(
      padding: const EdgeInsets.all(16.0),
      children: [
        Row(
          children: [
            Icon(
              Symbols.usb,
              size: 18.0,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8.0),
            Text(
              "USB EXCLUSIVE",
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 11.0,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
              ),
            ),
            const Spacer(),
            Container(
              width: 7.0,
              height: 7.0,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6.0),
            Text(
              statusLabel,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 12.0,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14.0),
        Text(
          deviceName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 24.0,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4.0),
        Text(
          subtitle,
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 13.0,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 14.0),
        Row(
          children: [
            Container(
              width: 6.0,
              height: 6.0,
              decoration: BoxDecoration(
                color: exclusive
                    ? const Color(0xFF34C759)
                    : const Color(0xFFFFB020),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8.0),
            Text(
              "OUTPUT LINK",
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 10.0,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.1,
              ),
            ),
            const SizedBox(width: 8.0),
            Text(
              linkLabel,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 13.0,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16.0),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _StatColumn(label: "FORMAT", value: formatLabel)),
            Expanded(child: _StatColumn(label: "DEPTH", value: depthLabel)),
            Expanded(child: _StatColumn(label: "USB ID", value: usbIdLabel)),
          ],
        ),
      ],
    );
  }

  Widget _buildTransportCard(BuildContext context, bool exclusive) {
    final scheme = Theme.of(context).colorScheme;
    final stats = _stats;
    final bufferedMs = stats?.bufferedMs ?? 0.0;
    final fraction = (bufferedMs / kUsbPrefillMs).clamp(0.0, 1.0).toDouble();
    final isoErrors = stats?.isoErrors ?? 0;
    final minText =
        _minBufferedMs != null ? "最低 ${_minBufferedMs!.round()} ms" : "最低 --";

    return MochiSection(
      padding: const EdgeInsets.all(16.0),
      children: [
        Row(
          children: [
            Text(
              "传输状态",
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 14.0,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              _transportStateLabel(exclusive),
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 13.0,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12.0),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              "${bufferedMs.round()} ms",
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 26.0,
                fontWeight: FontWeight.w700,
                height: 1.0,
              ),
            ),
            const SizedBox(width: 8.0),
            Padding(
              padding: const EdgeInsets.only(bottom: 2.0),
              child: Text(
                "缓冲区水位",
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12.0,
                ),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.only(bottom: 2.0),
              child: Text(
                "ISO $isoErrors",
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 12.0,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10.0),
        ClipRRect(
          borderRadius: BorderRadius.circular(4.0),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 5.0,
            backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
            color: scheme.primary,
          ),
        ),
        const SizedBox(height: 8.0),
        Row(
          children: [
            Text(
              "播放时建立目标水位",
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 11.0,
              ),
            ),
            const Spacer(),
            Text(
              minText,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 11.0,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSwitchCard(BuildContext context, bool exclusive) {
    final scheme = Theme.of(context).colorScheme;
    return MochiSection(
      padding: const EdgeInsets.fromLTRB(14.0, 8.0, 10.0, 6.0),
      children: [
        Row(
          children: [
            Container(
              width: 38.0,
              height: 38.0,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10.0),
              ),
              child: Icon(
                Symbols.usb,
                size: 22.0,
                color: scheme.primary,
              ),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Text(
                "USB 独占模式",
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 17.0,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            MochiSwitch(
              value: exclusive,
              onChanged: _busy ? null : (v) => _toggle(v),
            ),
          ],
        ),
        const SizedBox(height: 2.0),
        InkWell(
          borderRadius: BorderRadius.circular(12.0),
          onTap: _showExclusiveInfo,
          child: Padding(
            padding:
                const EdgeInsets.symmetric(vertical: 10.0, horizontal: 2.0),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        "了解 USB 独占输出",
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 15.0,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        "绕过系统音频栈，按源采样率 / 位深直通",
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12.0,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Symbols.chevron_right,
                  size: 20.0,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20.0, 12.0, 20.0, 0.0),
      child: Text(
        title,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.0,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _StatColumn extends StatelessWidget {
  const _StatColumn({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 10.0,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 4.0),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: scheme.onSurface,
            fontSize: 14.0,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.title,
    required this.value,
    required this.onTap,
  });

  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52.0),
        padding: const EdgeInsets.symmetric(vertical: 10.0),
        child: Row(
          children: [
            Text(
              title,
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: MochiTokens.bodySize,
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
            Text(
              value,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 14.0,
              ),
            ),
            const SizedBox(width: 4.0),
            Icon(
              Symbols.info,
              size: 18.0,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _DropdownTile<T> extends StatelessWidget {
  const _DropdownTile({
    required this.title,
    this.subtitle,
    required this.valueLabel,
    required this.currentValue,
    required this.items,
    required this.onSelected,
  });

  final String title;
  final String? subtitle;
  final String valueLabel;
  final T currentValue;
  final List<({T value, String label})> items;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<T>(
      initialValue: currentValue,
      onSelected: onSelected,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14.0)),
      itemBuilder: (context) => [
        for (final item in items)
          PopupMenuItem<T>(
            value: item.value,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.label,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 15.0,
                      fontWeight: item.value == currentValue
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
                if (item.value == currentValue)
                  Icon(
                    Symbols.check,
                    size: 18.0,
                    color: scheme.primary,
                  ),
              ],
            ),
          ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 52.0),
        padding: const EdgeInsets.symmetric(vertical: 10.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: MochiTokens.bodySize,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2.0),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: MochiTokens.subTextSize,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12.0),
            Text(
              valueLabel,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontSize: 14.0,
              ),
            ),
            const SizedBox(width: 2.0),
            Icon(
              Symbols.arrow_drop_down,
              size: 20.0,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.title, required this.value});

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12.0),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: MochiTokens.bodySize,
              fontWeight: FontWeight.w500,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 13.0,
            ),
          ),
        ],
      ),
    );
  }
}
