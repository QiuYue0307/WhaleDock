import 'dart:io';

import '../store.dart';

/// 应用内统一出网客户端：按设置里的代理地址走代理
///
/// Android 上 VPN 是系统级分流，应用内请求跟着系统走；这里额外支持
/// 「代理地址」直连模式（http://127.0.0.1:7890 这类本地代理）
Future<HttpClient> newHttpClient() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final proxy = await Store.proxy();
    if (proxy.isNotEmpty) {
      final u = Uri.tryParse(proxy.contains('://') ? proxy : 'http://$proxy');
      if (u != null && u.host.isNotEmpty) {
        final port = u.hasPort ? u.port : 7890;
        client.findProxy = (_) => 'PROXY ${u.host}:$port';
      }
    }
  } catch (_) {}
  return client;
}
