import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// DSH 前端连接：Cookie 鉴权 + RPC 调用 + mux 流
///
/// 协议对着 DSH 0.2.2 的网页版实现抓的：先用引擎地址里的 launch token 换一份
/// 签名 Cookie，之后 HTTP 与 WebSocket 都只认这份 Cookie（服务端不接受
/// Authorization 头，Host/Origin 不匹配会 403）。不引第三方 HTTP 库，
/// dart:io 的 HttpClient + WebSocket 足够，也少一类依赖风险。
class DshConnection {
  final Uri base;
  final String _cookie;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  DshConnection._(this.base, this._cookie);

  /// launchUrl 形如 http://127.0.0.1:3081/?token=xxx
  static Future<DshConnection> open(String launchUrl) async {
    final uri = Uri.parse(launchUrl);
    final token = uri.queryParameters['token'] ?? '';
    if (token.isEmpty) {
      throw StateError('引擎地址里没有 token，请重新启动一次 DSH');
    }
    final origin = Uri(scheme: uri.scheme, host: uri.host, port: uri.port);
    final probe = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await probe.openUrl(
        'GET',
        origin.replace(
          path: '/connect',
          queryParameters: {'token': token, 'interactions': 'answer'},
        ),
      );
      req.followRedirects = false;
      final resp = await req.close();
      await resp.drain<void>();
      final cookies = resp.headers['set-cookie'] ?? const <String>[];
      final pairs = <String>[];
      for (final c in cookies) {
        final v = c.split(';').first.trim();
        if (v.startsWith('dsh-auth')) pairs.add(v);
      }
      if (pairs.isEmpty) {
        throw StateError('引擎拒绝了连接（没有拿到鉴权 Cookie）');
      }
      return DshConnection._(origin, pairs.join('; '));
    } finally {
      probe.close(force: true);
    }
  }

  /// 调一个 unary 接口：POST /api/<method>
  /// 调一个 unary 接口并返回原始 value（可能是数组）
  ///
  /// 大多数接口返回对象；schedule/catalog 这类直接返回数组，
  /// 不能按对象强转，否则会静默变成空值。
  Future<Object?> callRaw(String method, Map<String, dynamic> args) async {
    final req = await _http.postUrl(base.replace(path: '/api/$method'));
    req.headers.contentType = ContentType.json;
    req.headers.set('Cookie', _cookie);
    req.write(
      jsonEncode({
        'type': 'client-request',
        'rpcId': '${DateTime.now().microsecondsSinceEpoch}',
        'method': method,
        'payload': {'args': args},
      }),
    );
    final resp = await req.close();
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      throw StateError('引擎返回 HTTP ${resp.statusCode}');
    }
    final j = jsonDecode(body) as Map<String, dynamic>;
    final result = j['result'];
    if (result is! Map || result['ok'] != true) {
      final err = result is Map ? result['error'] : null;
      final msg = err is Map ? (err['message']?.toString() ?? '') : '';
      throw StateError(msg.isEmpty ? '引擎调用失败' : msg);
    }
    return result['value'];
  }

  /// 返回对象结果的便捷封装；数组结果用 [callRaw]
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> args,
  ) async {
    final value = await callRaw(method, args);
    return value is Map<String, dynamic> ? value : <String, dynamic>{};
  }

  /// 开一条 mux 流（$events / session/follow）。收到 end 或取消时结束
  Stream<Map<String, dynamic>> stream(
    String endpoint,
    Map<String, dynamic> args,
  ) {
    late final StreamController<Map<String, dynamic>> ctrl;
    WebSocket? ws;
    void closeQuietly() {
      if (!ctrl.isClosed) ctrl.close();
    }

    ctrl = StreamController<Map<String, dynamic>>(
      onListen: () async {
        try {
          final wsUri = base.replace(
            scheme: base.scheme == 'https' ? 'wss' : 'ws',
            path: '/api/remote.mux',
          );
          ws = await WebSocket.connect(
            wsUri.toString(),
            headers: {'Cookie': _cookie},
          );
          ws!.add(
            jsonEncode({
              'type': 'open',
              'streamId': 's1',
              'endpoint': endpoint,
              'payload': {'args': args},
            }),
          );
          ws!.listen(
            (data) {
              try {
                final m = jsonDecode(data as String) as Map<String, dynamic>;
                switch (m['type']) {
                  case 'item':
                    final v = m['value'];
                    if (v is Map<String, dynamic>) ctrl.add(v);
                    break;
                  case 'end':
                    closeQuietly();
                    break;
                  case 'error':
                    final e = m['error'];
                    final msg = e is Map
                        ? (e['message']?.toString() ?? '')
                        : '';
                    if (!ctrl.isClosed) {
                      ctrl.addError(StateError(msg.isEmpty ? '流异常' : msg));
                    }
                    break;
                }
              } catch (_) {
                // 单帧解析失败不致命：丢掉这一帧，流继续
              }
            },
            onDone: closeQuietly,
            onError: (Object e) {
              if (!ctrl.isClosed) ctrl.addError(e);
            },
          );
        } catch (e) {
          if (!ctrl.isClosed) ctrl.addError(e);
        }
      },
      onCancel: () async {
        try {
          await ws?.close();
        } catch (_) {}
      },
    );
    return ctrl.stream;
  }

  void close() {
    try {
      _http.close(force: true);
    } catch (_) {}
  }
}
