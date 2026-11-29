import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 一个供应商账户：账户区里的一张卡片
class ProviderAccount {
  final String id; // 本地唯一 id
  final String name; // 用户自定义名称（显示在分栏上）
  final String provider; // 供应商展示名（如 Claude）
  final String baseUrl; // API 地址（OpenAI 兼容为主）
  final String apiKey;
  final int createdAt;

  const ProviderAccount({
    required this.id,
    required this.name,
    required this.provider,
    required this.baseUrl,
    required this.apiKey,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'provider': provider,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'createdAt': createdAt,
      };

  factory ProviderAccount.fromJson(Map<String, dynamic> j) => ProviderAccount(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        provider: j['provider']?.toString() ?? '',
        baseUrl: j['baseUrl']?.toString() ?? '',
        apiKey: j['apiKey']?.toString() ?? '',
        createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
      );
}

/// 预设供应商：点下拉直接填名字与地址
class ProviderPreset {
  final String name;
  final String baseUrl;
  const ProviderPreset(this.name, this.baseUrl);
}

const List<ProviderPreset> kProviderPresets = [
  ProviderPreset('DeepSeek', 'https://api.deepseek.com'),
  ProviderPreset('Claude（Anthropic）', 'https://api.anthropic.com/v1'),
  ProviderPreset('OpenAI（ChatGPT）', 'https://api.openai.com/v1'),
  ProviderPreset('Kimi（Moonshot）', 'https://api.moonshot.cn/v1'),
  ProviderPreset('GLM（智谱）', 'https://open.bigmodel.cn/api/paas/v4'),
  ProviderPreset('Grok（xAI）', 'https://api.x.ai/v1'),
  ProviderPreset('硅基流动 SiliconFlow', 'https://api.siliconflow.cn/v1'),
  ProviderPreset('自定义', ''),
];

/// 账户存取
class AccountStore {
  static const _key = 'provider_accounts_v1';

  static Future<List<ProviderAccount>> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map(ProviderAccount.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<ProviderAccount> accounts) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(
        _key, jsonEncode(accounts.map((e) => e.toJson()).toList()));
  }
}
