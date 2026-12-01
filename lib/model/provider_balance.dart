import 'dart:async';
import 'dart:convert';

import '../util/http.dart';
import 'provider_account.dart';

/// 供应商余额（只有部分供应商有公开的余额接口）
class ProviderBalance {
  final String total;
  final String currency;
  const ProviderBalance(this.total, this.currency);
}

Future<Map<String, dynamic>?> _getJson(
  String url,
  Map<String, String> headers,
) async {
  final client = await newHttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    headers.forEach(req.headers.set);
    final resp = await req.close().timeout(const Duration(seconds: 20));
    final text = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(text);
    return data is Map<String, dynamic> ? data : null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// 测试连接：用最便宜的「列模型」接口验证 Key 有效，不发对话不花钱
Future<bool> testProviderConnection(ProviderAccount a) async {
  final base = a.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return false;
  final isAnthropic = a.provider.toLowerCase().contains('claude') ||
      a.provider.toLowerCase().contains('anthropic');
  final url = '$base/models';
  final headers = <String, String>{
    if (isAnthropic) 'x-api-key': a.apiKey,
    if (!isAnthropic) 'Authorization': 'Bearer ${a.apiKey}',
    if (isAnthropic) 'anthropic-version': '2023-06-01',
    'Content-Type': 'application/json',
  };
  final data = await _getJson(url, headers);
  return data != null;
}

/// 查余额：DeepSeek / Kimi 有公开接口；其余供应商返回 null（卡片显示「已连接」）
Future<ProviderBalance?> fetchProviderBalance(ProviderAccount a) async {
  final name = a.provider.toLowerCase();
  final base = a.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  final auth = <String, String>{
    'Authorization': 'Bearer ${a.apiKey}',
    'Content-Type': 'application/json',
  };

  if (name.contains('deepseek')) {
    final data = await _getJson('$base/user/balance', auth);
    if (data == null) return null;
    final infos = data['balance_infos'];
    if (infos is List && infos.isNotEmpty && infos.first is Map) {
      final first = infos.first as Map;
      final total = first['total_balance']?.toString() ?? '';
      final cur = first['currency']?.toString() ?? 'CNY';
      if (total.isNotEmpty) return ProviderBalance(total, cur);
    }
    return null;
  }

  if (name.contains('kimi') || name.contains('moonshot')) {
    final data = await _getJson('$base/users/me/balance', auth);
    if (data == null) return null;
    // 兼容两种返回：{data:{available_balance:...}} 与 {available_balance:...}
    final m = (data['data'] is Map) ? data['data'] as Map : data;
    final v = m['available_balance'] ?? m['balance'];
    if (v is num) return ProviderBalance(v.toStringAsFixed(2), 'CNY');
    return null;
  }

  return null;
}

/// 拉供应商的模型列表（OpenAI 兼容 / Anthropic / 自定义网关都试一下）
Future<List<String>> fetchProviderModels(ProviderAccount a) async {
  final base = a.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return const [];
  final isAnthropic = a.provider.toLowerCase().contains('claude') ||
      a.provider.toLowerCase().contains('anthropic');
  final headers = <String, String>{
    if (isAnthropic) 'x-api-key': a.apiKey,
    if (!isAnthropic) 'Authorization': 'Bearer ${a.apiKey}',
    if (isAnthropic) 'anthropic-version': '2023-06-01',
    'Content-Type': 'application/json',
  };
  final data = await _getJson('$base/models', headers);
  if (data == null) return const [];
  final list = data['data'];
  if (list is! List) return const [];
  return [
    for (final m in list)
      if (m is Map && m['id'] != null) m['id'].toString(),
  ]..sort();
}
