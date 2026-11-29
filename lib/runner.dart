import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'model/service_status.dart';

/// 单次容器操作的结果
class TaskResult {
  final bool ok;
  final String title;
  final String message;
  final String log;
  const TaskResult({
    required this.ok,
    required this.title,
    required this.message,
    this.log = '',
  });
}

/// 账户余额信息
class Balance {
  final bool available;
  final String currency;
  final String total;
  final String granted;
  final String toppedUp;
  const Balance({
    required this.available,
    required this.currency,
    required this.total,
    required this.granted,
    required this.toppedUp,
  });
}

/// 执行层接口：真实现见 ContainerRunner（在 Termux 前缀里直接 exec）
abstract class Runner {
  Future<AppStatus> status();
  Future<TaskResult> deploy();
  Future<TaskResult> start(String serviceId);
  Future<TaskResult> stop(String serviceId);
  Future<Balance?> balance(String apiKey);
}

class FakeRunner implements Runner {
  @override
  Future<AppStatus> status() async {
    final raw = await rootBundle.loadString('assets/fixture_status.json');
    return AppStatus.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<TaskResult> deploy() async {
    await Future<void>.delayed(const Duration(milliseconds: 600));
    return const TaskResult(
      ok: true,
      title: '部署完成',
      message: 'DSH 引擎已就绪，可在工作台开始对话',
      log: '>>> [1/4] Node 就绪\n>>> [2/4] DSH 就绪\n>>> [4/4] 部署完成',
    );
  }

  @override
  Future<TaskResult> start(String serviceId) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return TaskResult(ok: true, title: '已启动', message: '$serviceId 正在运行');
  }

  @override
  Future<TaskResult> stop(String serviceId) async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return TaskResult(ok: true, title: '已停止', message: '$serviceId 已停止');
  }

  @override
  Future<Balance?> balance(String apiKey) => DeepSeekApi.balance(apiKey);
}

/// DeepSeek 余额查询：调用真实接口，供两个实现共用
class DeepSeekApi {
  static Future<Balance?> balance(String apiKey) async {
    if (apiKey.isEmpty) return null;
    try {
      final resp = await http.get(
        Uri.parse('https://api.deepseek.com/user/balance'),
        headers: {
          'Authorization': 'Bearer $apiKey',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(resp.bodyBytes)) as Map<String, dynamic>;
      final infos = (data['balance_infos'] as List?) ?? const [];
      if (infos.isEmpty) return null;
      final info = infos.first as Map<String, dynamic>;
      return Balance(
        available: data['is_available'] == true,
        currency: info['currency'] as String? ?? 'CNY',
        total: info['total_balance']?.toString() ?? '0',
        granted: info['granted_balance']?.toString() ?? '0',
        toppedUp: info['topped_up_balance']?.toString() ?? '0',
      );
    } catch (_) {
      return null;
    }
  }
}
