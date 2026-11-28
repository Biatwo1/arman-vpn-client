import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'karing_bridge.dart';
import 'karing_controller.dart';
import 'karing_store.dart';
import 'proxy_node.dart';

class KaringApp extends StatefulWidget {
  const KaringApp({super.key, this.controller});

  final KaringController? controller;

  @override
  State<KaringApp> createState() => _KaringAppState();
}

class _KaringAppState extends State<KaringApp> {
  late final KaringController controller;
  int index = 0;
  bool ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.controller != null) {
      controller = widget.controller!;
      if (mounted) setState(() => ready = true);
      return;
    }
    final directory = await KaringBridge.dataDir();
    controller = KaringController(KaringStore(Directory(directory)));
    await controller.load();
    if (!mounted) return;
    setState(() => ready = true);
  }

  @override
  void dispose() {
    if (ready) controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ready) {
      return const MaterialApp(
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return MaterialApp(
      title: 'Arman Karing',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6750A4),
          brightness: Brightness.dark,
        ),
      ),
      home: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final pages = [
            _HomePage(controller: controller),
            _NodesPage(controller: controller),
            _RulesPage(controller: controller),
            _SettingsPage(controller: controller),
          ];
          return Scaffold(
            body: SafeArea(child: pages[index]),
            bottomNavigationBar: NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (value) => setState(() => index = value),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  label: '控制',
                ),
                NavigationDestination(
                  icon: Icon(Icons.dns_outlined),
                  label: '节点',
                ),
                NavigationDestination(
                  icon: Icon(Icons.alt_route_rounded),
                  label: '分流',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  label: '设置',
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HomePage extends StatelessWidget {
  const _HomePage({required this.controller});

  final KaringController controller;

  @override
  Widget build(BuildContext context) {
    final preferences = controller.preferences;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Arman Karing', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        const Text('自定义配置管理 · 系统 VPN 由 Karing 执行'),
        const SizedBox(height: 20),
        _StatusCard(controller: controller),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('当前配置', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  '${preferences.configName} · ${preferences.nodes.length} 个节点',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: preferences.nodes.isEmpty || controller.busy
                      ? null
                      : () => controller.installConfig(),
                  icon: const Icon(Icons.download_for_offline_outlined),
                  label: const Text('导入配置到 Karing'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: controller.busy ? null : controller.connect,
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('连接'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: controller.busy
                            ? null
                            : controller.disconnect,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('断开'),
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  onPressed: controller.busy ? null : controller.reconnect,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重连'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        const _HelpCard(),
        if (controller.busy) ...[
          const SizedBox(height: 16),
          const LinearProgressIndicator(),
        ],
        if (controller.message != null) ...[
          const SizedBox(height: 16),
          Text(
            controller.message!,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.controller});

  final KaringController controller;

  @override
  Widget build(BuildContext context) {
    final installed = controller.karingInstalled;
    return Card(
      color: installed ? const Color(0xFF1F3B2D) : const Color(0xFF4A2525),
      child: ListTile(
        leading: Icon(
          installed ? Icons.check_circle_outline : Icons.error_outline,
        ),
        title: Text(installed ? 'Karing 已安装' : '未检测到 Karing'),
        subtitle: Text(installed ? '可以导入配置并唤起连接' : '请先安装官方 Karing'),
        trailing: IconButton(
          onPressed: controller.refreshInstallState,
          icon: const Icon(Icons.refresh),
        ),
      ),
    );
  }
}

class _HelpCard extends StatelessWidget {
  const _HelpCard();

  @override
  Widget build(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('使用顺序'),
            SizedBox(height: 8),
            Text('1. 在“节点”页导入 VLESS / VMess / Trojan / Shadowsocks 链接。'),
            Text('2. 在“设置”页配置 HTTPS Config Worker。'),
            Text('3. 回到这里导入配置，并在 Karing 中确认。'),
            Text('4. 在 Karing 中选择配置和节点，然后点击连接。'),
            SizedBox(height: 8),
            Text('自研 App 不读取 Karing 的实时状态；连接、测速和当前节点请在 Karing 内查看。'),
          ],
        ),
      ),
    );
  }
}

class _NodesPage extends StatefulWidget {
  const _NodesPage({required this.controller});

  final KaringController controller;

  @override
  State<_NodesPage> createState() => _NodesPageState();
}

class _NodesPageState extends State<_NodesPage> {
  final links = TextEditingController();
  final subscription = TextEditingController();

  @override
  void dispose() {
    links.dispose();
    subscription.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('节点管理', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        TextField(
          controller: links,
          minLines: 4,
          maxLines: 8,
          decoration: const InputDecoration(
            labelText: '节点链接',
            hintText: '每行一个 vless://、vmess://、trojan:// 或 ss:// 链接',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: controller.busy || links.text.trim().isEmpty
              ? null
              : () => controller.importText(links.text),
          icon: const Icon(Icons.playlist_add_rounded),
          label: const Text('导入节点链接'),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: subscription,
          decoration: const InputDecoration(
            labelText: '订阅地址',
            hintText: 'https://example.com/subscribe',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: controller.busy || subscription.text.trim().isEmpty
              ? null
              : () => controller.importSubscription(subscription.text),
          icon: const Icon(Icons.cloud_download_outlined),
          label: const Text('更新订阅'),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(
                '已保存 ${controller.preferences.nodes.length} 个节点',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: controller.busy || controller.preferences.nodes.isEmpty
                  ? null
                  : controller.testAll,
              icon: const Icon(Icons.network_check_rounded),
              label: const Text('TCP 测速'),
            ),
          ],
        ),
        for (final node in controller.preferences.nodes)
          _NodeCard(node: node, controller: controller),
        if (controller.message != null) ...[
          const SizedBox(height: 12),
          Text(controller.message!),
        ],
      ],
    );
  }
}

class _NodeCard extends StatelessWidget {
  const _NodeCard({required this.node, required this.controller});

  final ProxyNode node;
  final KaringController controller;

  @override
  Widget build(BuildContext context) {
    final key = '${node.name}\u0000${node.server}\u0000${node.port}';
    final value = controller.latency[key];
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          child: Text(node.type.substring(0, 1).toUpperCase()),
        ),
        title: Text(node.name),
        subtitle: Text('${node.type} · ${node.server}:${node.port}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (controller.latency.containsKey(key))
              controller.testingNodes.contains(key)
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Text(value == null ? '超时' : '$value ms'),
            IconButton(
              onPressed: controller.busy
                  ? null
                  : () => controller.testNode(node),
              icon: const Icon(Icons.speed_outlined),
            ),
            IconButton(
              onPressed: controller.busy
                  ? null
                  : () => controller.removeNode(node.name),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _RulesPage extends StatefulWidget {
  const _RulesPage({required this.controller});

  final KaringController controller;

  @override
  State<_RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<_RulesPage> {
  late final TextEditingController rules;

  @override
  void initState() {
    super.initState();
    rules = TextEditingController(text: widget.controller.preferences.rules);
  }

  @override
  void dispose() {
    rules.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('分流规则', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        const Text('每行一条 Clash 规则。PROXY 是手动选节点组，AUTO 是自动测速组。'),
        const SizedBox(height: 12),
        TextField(
          controller: rules,
          minLines: 12,
          maxLines: 24,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.icon(
              onPressed: widget.controller.busy
                  ? null
                  : () => widget.controller.saveRules(rules.text),
              icon: const Icon(Icons.save_outlined),
              label: const Text('保存规则'),
            ),
            OutlinedButton.icon(
              onPressed: () => rules.text = KaringPreferences.defaultRules,
              icon: const Icon(Icons.restart_alt),
              label: const Text('恢复默认'),
            ),
            OutlinedButton.icon(
              onPressed: widget.controller.preferences.nodes.isEmpty
                  ? null
                  : () => showDialog<void>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('生成的 Clash 配置'),
                        content: SingleChildScrollView(
                          child: SelectableText(
                            widget.controller.yaml(),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
              icon: const Icon(Icons.code_rounded),
              label: const Text('预览 YAML'),
            ),
          ],
        ),
        if (widget.controller.message != null) ...[
          const SizedBox(height: 12),
          Text(widget.controller.message!),
        ],
      ],
    );
  }
}

class _SettingsPage extends StatefulWidget {
  const _SettingsPage({required this.controller});

  final KaringController controller;

  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage> {
  late final TextEditingController name;
  late final TextEditingController worker;
  late final TextEditingController token;
  bool obscure = true;

  @override
  void initState() {
    super.initState();
    final preferences = widget.controller.preferences;
    name = TextEditingController(text: preferences.configName);
    worker = TextEditingController(text: preferences.workerUrl);
    token = TextEditingController(text: preferences.uploadToken);
  }

  @override
  void dispose() {
    name.dispose();
    worker.dispose();
    token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('设置', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        TextField(
          controller: name,
          decoration: const InputDecoration(
            labelText: '配置名称',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: controller.busy
              ? null
              : () => controller.saveName(name.text),
          icon: const Icon(Icons.save_outlined),
          label: const Text('保存名称'),
        ),
        const SizedBox(height: 24),
        Text(
          'HTTPS Config Worker',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        const Text('用于把包含节点密码的 YAML 临时托管给 Karing。Worker 地址和上传令牌不会发送给第三方。'),
        const SizedBox(height: 12),
        TextField(
          controller: worker,
          decoration: const InputDecoration(
            labelText: 'Worker 地址',
            hintText: 'https://your-worker.example.workers.dev',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: token,
          obscureText: obscure,
          decoration: InputDecoration(
            labelText: '上传令牌',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              onPressed: () => setState(() => obscure = !obscure),
              icon: Icon(
                obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: controller.busy
              ? null
              : () =>
                    controller.saveWorker(url: worker.text, token: token.text),
          icon: const Icon(Icons.cloud_upload_outlined),
          label: const Text('保存 Worker'),
        ),
        const SizedBox(height: 24),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: controller.preferences.nodes.isEmpty
                  ? null
                  : controller.shareYaml,
              icon: const Icon(Icons.ios_share_rounded),
              label: const Text('导出 YAML'),
            ),
            OutlinedButton.icon(
              onPressed: controller.hostedConfigId == null
                  ? null
                  : controller.deleteHostedConfig,
              icon: const Icon(Icons.delete_forever_outlined),
              label: const Text('删除托管配置'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (controller.message != null) Text(controller.message!),
      ],
    );
  }
}
