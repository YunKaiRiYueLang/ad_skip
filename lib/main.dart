import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() {
  runApp(const AdSkipApp());
}

class AdSkipApp extends StatelessWidget {
  const AdSkipApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '广告跳过',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2F6FED)),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  static const _control = MethodChannel('ad_skip/control');
  static const _eventChannel = EventChannel('ad_skip/events');

  bool _serviceEnabled = false;
  bool _serviceRunning = false;
  bool _autoSkip = true;
  int _skippedCount = 0;
  final List<String> _logs = [];
  List<String> _debugLogs = [];
  bool _debugEnabled = false;
  StreamSubscription<dynamic>? _eventSubscription;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        if (!mounted) return;
        setState(() {
          _logs.insert(0, event.toString());
          if (_logs.length > 30) _logs.removeLast();
          _skippedCount += 1;
        });
      },
      onError: (_) {
        // 非 Android 平台（如测试环境）没有原生实现，忽略即可
      },
    );

    _refresh();
    // 用户可能长时间停留在系统设置页，轮询让页面状态回来后立刻同步
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _checkServiceState();
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _eventSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<List<String>> _fetchDebugLogs() async {
    final logs = await _control.invokeMethod<List<dynamic>>('getDebugLog') ?? const [];
    return logs.map((e) => e.toString()).toList();
  }

  Future<void> _refresh() async {
    try {
      final enabled = await _control.invokeMethod<bool>('isServiceEnabled') ?? false;
      final running = await _control.invokeMethod<bool>('isServiceRunning') ?? false;
      final autoSkip = await _control.invokeMethod<bool>('isAutoSkipEnabled') ?? true;
      final count = await _control.invokeMethod<int>('getSkippedCount') ?? 0;
      final debugEnabled = await _control.invokeMethod<bool>('isDebugLogEnabled') ?? false;
      final debugLogs = debugEnabled ? await _fetchDebugLogs() : <String>[];
      if (!mounted) return;
      setState(() {
        _serviceEnabled = enabled;
        _serviceRunning = running;
        _autoSkip = autoSkip;
        _skippedCount = count;
        _debugEnabled = debugEnabled;
        _debugLogs = debugLogs;
      });
    } catch (_) {
      // 忽略：原生通道不可用时保持默认状态
    }
  }

  Future<void> _checkServiceState() async {
    try {
      final enabled = await _control.invokeMethod<bool>('isServiceEnabled') ?? false;
      final running = await _control.invokeMethod<bool>('isServiceRunning') ?? false;
      final count = await _control.invokeMethod<int>('getSkippedCount') ?? 0;
      if (enabled != _serviceEnabled || running != _serviceRunning || count != _skippedCount) {
        final debugLogs = _debugEnabled ? await _fetchDebugLogs() : <String>[];
        if (!mounted) return;
        setState(() {
          _serviceEnabled = enabled;
          _serviceRunning = running;
          _skippedCount = count;
          _debugLogs = debugLogs;
        });
      }
    } catch (_) {
      // 忽略轮询时的偶发错误
    }
  }

  Future<void> _refreshDebugLogs() async {
    if (!_debugEnabled) return;
    try {
      final debugLogs = await _fetchDebugLogs();
      if (!mounted) return;
      setState(() => _debugLogs = debugLogs);
    } catch (_) {
      // 忽略
    }
  }

  Future<void> _clearDebugLogs() async {
    try {
      await _control.invokeMethod<bool>('clearDebugLog');
    } catch (_) {
      // 忽略
    }
    if (!mounted) return;
    setState(() => _debugLogs = []);
  }

  Future<void> _toggleDebugLogs(bool value) async {
    setState(() {
      _debugEnabled = value;
      if (!value) _debugLogs = [];
    });
    try {
      await _control.invokeMethod<bool>('setDebugLogEnabled', {'enabled': value});
      if (value) {
        await _refreshDebugLogs();
      }
    } catch (_) {
      // 忽略
    }
  }

  Future<void> _openAccessibilitySettings() async {
    try {
      await _control.invokeMethod<bool>('openAccessibilitySettings');
    } catch (_) {
      // 忽略
    }
  }

  Future<void> _toggleAutoSkip(bool value) async {
    setState(() => _autoSkip = value);
    try {
      await _control.invokeMethod<bool>('setAutoSkipEnabled', {'enabled': value});
    } catch (_) {
      // 忽略
    }
  }

  Future<void> _resetCount() async {
    try {
      await _control.invokeMethod<bool>('resetSkippedCount');
    } catch (_) {
      // 忽略
    }
    if (!mounted) return;
    setState(() {
      _skippedCount = 0;
      _logs.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              _Header(serviceEnabled: _serviceEnabled, serviceRunning: _serviceRunning),
              const SizedBox(height: 16),
              _StatusCard(
                serviceEnabled: _serviceEnabled,
                serviceRunning: _serviceRunning,
                skippedCount: _skippedCount,
                autoSkip: _autoSkip,
                onOpenSettings: _openAccessibilitySettings,
                onToggleAutoSkip: _toggleAutoSkip,
                onResetCount: _resetCount,
              ),
              const SizedBox(height: 16),
              const _GuideCard(),
              const SizedBox(height: 16),
              _LogCard(logs: _logs),
              const SizedBox(height: 16),
              _DebugCard(
                logs: _debugLogs,
                enabled: _debugEnabled,
                onToggle: _toggleDebugLogs,
                onRefresh: _refreshDebugLogs,
                onClear: _clearDebugLogs,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.serviceEnabled, required this.serviceRunning});

  final bool serviceEnabled;
  final bool serviceRunning;

  String get _subtitle {
    if (serviceRunning) return '无障碍服务运行中，开屏广告会自动点击跳过';
    if (serviceEnabled) return '系统设置里已开启，但服务未连接：请到无障碍设置里关掉再打开一次';
    return '开启无障碍服务后即可自动跳过开屏广告';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(Icons.fast_forward_rounded, color: colorScheme.onPrimaryContainer),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '广告跳过',
                style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                _subtitle,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.serviceEnabled,
    required this.serviceRunning,
    required this.skippedCount,
    required this.autoSkip,
    required this.onOpenSettings,
    required this.onToggleAutoSkip,
    required this.onResetCount,
  });

  final bool serviceEnabled;
  final bool serviceRunning;
  final int skippedCount;
  final bool autoSkip;
  final VoidCallback onOpenSettings;
  final ValueChanged<bool> onToggleAutoSkip;
  final VoidCallback onResetCount;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final Color stateColor;
    final Color stateBackground;
    final Color stateIconColor;
    final IconData stateIcon;
    final String stateText;
    if (serviceRunning) {
      stateColor = Colors.green.shade800;
      stateBackground = Colors.green.shade100;
      stateIconColor = Colors.green.shade800;
      stateIcon = Icons.check_rounded;
      stateText = '运行中';
    } else if (serviceEnabled) {
      stateColor = Colors.orange.shade800;
      stateBackground = Colors.orange.shade100;
      stateIconColor = Colors.orange.shade800;
      stateIcon = Icons.warning_amber_rounded;
      stateText = '已开启，未连接';
    } else {
      stateColor = colorScheme.error;
      stateBackground = colorScheme.errorContainer;
      stateIconColor = colorScheme.onErrorContainer;
      stateIcon = Icons.error_outline_rounded;
      stateText = '未开启';
    }

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: stateBackground,
                  child: Icon(stateIcon, color: stateIconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '无障碍服务',
                        style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        stateText,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: stateColor,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: onOpenSettings,
                  child: Text(serviceEnabled ? '去管理' : '去开启'),
                ),
              ],
            ),
            if (serviceEnabled && !serviceRunning) ...[
              const SizedBox(height: 12),
              Text(
                '系统设置里虽然显示已开启，但服务并没有真正连上（覆盖安装、被系统清理后常见）。'
                '请点右侧按钮进入无障碍设置，把“广告跳过服务”关掉再打开一次。'
                '小米/红米手机还需要在应用信息里把省电策略设为“无限制”、开启自启动，并在最近任务里锁定本应用。',
                style: textTheme.bodySmall?.copyWith(color: Colors.orange.shade900, height: 1.45),
              ),
            ],
            const Divider(height: 32),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '已跳过',
                        style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$skippedCount 次',
                        style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: skippedCount == 0 ? null : onResetCount,
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('清零'),
                ),
              ],
            ),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: autoSkip,
              onChanged: onToggleAutoSkip,
              title: const Text('自动跳过开屏广告'),
              subtitle: const Text('关闭后无障碍服务仍保持连接，但不会执行点击'),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tips_and_updates_outlined, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '使用说明',
                  style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const _StepItem(index: '1', text: '点击“去开启”，在系统无障碍列表中找到“广告跳过服务”并打开。'),
            const _StepItem(
              index: '2',
              text: 'Android 13 及以上机型（尤其是侧载安装的 APK）如果开关是灰色的，先进入“应用信息 → 右上角菜单 → 允许受限设置”。',
            ),
            const _StepItem(
              index: '2b',
              text: '小米/红米（HyperOS/MIUI）：应用信息 → 省电策略选“无限制”、开启自启动；最近任务里长按本应用加锁。覆盖安装后系统可能只是把开关留在列表里，需要到无障碍设置里关掉再打开一次。',
            ),
            const _StepItem(
              index: '3',
              text: '之后正常使用手机即可：出现“跳过 / 跳过广告 / 跳过 5秒 / 5秒跳过 / Skip Ad”等按钮时，服务会自动点击。',
            ),
            const _StepItem(
              index: '4',
              text: '如果某次没有跳成功：在本页最下方打开“记录诊断日志”，复现一次漏跳后回到本页查看，日志会记录当时命中的节点以及“可疑但未命中”的按钮文字。平时请保持关闭以省电。',
            ),
            const _StepItem(
              index: '5',
              text: '本示例只处理开屏广告的跳过按钮，不读取输入内容，也不上传任何数据。',
            ),
          ],
        ),
      ),
    );
  }
}

class _StepItem extends StatelessWidget {
  const _StepItem({required this.index, required this.text});

  final String index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: colorScheme.primaryContainer, shape: BoxShape.circle),
            child: Text(
              index,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(height: 1.45))),
        ],
      ),
    );
  }
}

class _LogCard extends StatelessWidget {
  const _LogCard({required this.logs});

  final List<String> logs;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.history_rounded, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '最近跳过',
                  style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (logs.isEmpty)
              Text(
                '还没有跳过记录。开启服务后，回到桌面打开任意带开屏广告的应用试试。',
                style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
              )
            else
              ...logs.map(
                (log) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.check_circle_outline_rounded, size: 16, color: colorScheme.primary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(log, style: textTheme.bodySmall)),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DebugCard extends StatelessWidget {
  const _DebugCard({
    required this.logs,
    required this.enabled,
    required this.onToggle,
    required this.onRefresh,
    required this.onClear,
  });

  final List<String> logs;
  final bool enabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onRefresh;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.bug_report_outlined, size: 20, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '诊断日志',
                    style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (enabled)
                  IconButton(
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    tooltip: '刷新',
                  ),
                if (enabled)
                  IconButton(
                    onPressed: logs.isEmpty ? null : onClear,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                    tooltip: '清空',
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: enabled,
              onChanged: onToggle,
              title: const Text('记录诊断日志'),
              subtitle: const Text('默认关闭以省电；排查漏跳时打开，复现后回来查看'),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: !enabled
                  ? Text(
                      '诊断日志已关闭：服务正常跳过时不会收集可疑节点、不写日志。需要排查漏跳时打开上方开关，复现一次后回到本页查看。',
                      style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    )
                  : logs.isEmpty
                      ? Text(
                          '暂无诊断日志。复现问题后回到本页下拉刷新或点右上角刷新按钮，这里会显示每次扫描的窗口、命中的按钮，以及“可疑但未命中”的按钮文字。',
                          style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                        )
                      : SelectableText(
                          logs.reversed.join('\n'),
                          style: const TextStyle(fontSize: 11, height: 1.5, fontFamily: 'monospace'),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
