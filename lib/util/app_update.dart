import 'dart:convert';

import 'package:http/http.dart' as http;

import '../version.dart';

/// 一次可用的应用更新
class AppUpdate {
  final String tag;
  final int build;
  final String apkUrl;
  final String notes;

  const AppUpdate({
    required this.tag,
    required this.build,
    required this.apkUrl,
    required this.notes,
  });
}

/// 检查应用自身更新
///
/// 只读 GitHub Releases 的最新一条：标签形如 build-<run>，与内置构建号比较；
/// 有更新的构建才返回，否则返回 null。网络失败时返回 null，不打扰用户。
class UpdateCheck {
  static const _api =
      'https://api.github.com/repos/QiuYue0307/WhaleDock/releases/latest';

  static Future<AppUpdate?> latest() async {
    try {
      final resp = await http
          .get(
            Uri.parse(_api),
            headers: {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final tag = j['tag_name']?.toString() ?? '';
      final m = RegExp(r'build-(\d+)').firstMatch(tag);
      final build = int.tryParse(m?.group(1) ?? '') ?? 0;
      if (build <= kAppBuild) return null;
      var apkUrl = '';
      final assets = (j['assets'] as List?) ?? const [];
      for (final a in assets) {
        if (a is! Map) continue;
        final name = a['name']?.toString() ?? '';
        if (name.endsWith('.apk')) {
          apkUrl = a['browser_download_url']?.toString() ?? '';
          if (apkUrl.isNotEmpty) break;
        }
      }
      if (apkUrl.isEmpty) return null;
      return AppUpdate(
        tag: tag,
        build: build,
        apkUrl: apkUrl,
        notes: j['body']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }
}
