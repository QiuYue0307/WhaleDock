import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../util/app_log.dart';

/// DSH 前端连接：Cookie 鉴权 + RPC 调用 + mux 流
///
/// 协议对着 DSH 0.2.2 的网页版实现抓的：先用引擎地址里的 launch token 换一份
/// 签名 Cookie，之后 HTTP 与 WebSocket 都只认这份 Cookie（服务端不接受
/// Authorization 头，Host/Origin 不匹配会 403）。不引第三方 HTTP 库，
/// dart:io 的 HttpClient + WebSocket 足够，也少一类依赖风险。
class DshConnection {
  final Uri base;
  String _cookie;
  String _token = '';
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
    final conn = DshConnection._(origin, '');
    conn._token = token;
    await conn._login();
    return conn;
  }

  /// 用 launch token 换 Cookie；WS 401 时也靠它重新登录
  Future<void> _login() async {
    final probe = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await probe.openUrl(
        'GET',
        base.replace(
          path: '/connect',
          queryParameters: {'token': _token, 'interactions': 'answer'},
        ),
      );
      req.followRedirects = false;
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      final cookies = resp.headers['set-cookie'] ?? const <String>[];
      final pairs = <String>[];
      for (final c in cookies) {
        final v = c.split(';').first.trim();
        if (v.startsWith('dsh-auth')) pairs.add(v);
      }
      if (pairs.isEmpty) {
        AppLog.info('登录引擎失败 HTTP ${resp.statusCode} body=${body.substring(0, body.length.clamp(0, 200))}');
        throw StateError('引擎拒绝了连接（HTTP ${resp.statusCode}，没有拿到鉴权 Cookie）');
      }
      _cookie = pairs.join('; ');
      AppLog.info('登录引擎成功 HTTP ${resp.statusCode}');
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

  /// 取接口返回的二进制（例如工作区图片）
  ///
  /// 引擎可能直接回原始字节、multipart 的一部分，或 JSON 里的 base64；
  /// 三种都兼容，拿不到图片身份时返回 null。
  Future<Uint8List?> fetchBytes(
    String method,
    Map<String, dynamic> args,
  ) async {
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
    final chunks = <int>[];
    await for (final c in resp) {
      chunks.addAll(c);
    }
    if (resp.statusCode != 200) return null;
    final bytes = Uint8List.fromList(chunks);
    final ct = resp.headers.contentType?.mimeType ?? '';
    if (ct.startsWith('image/') || ct == 'application/octet-stream') {
      return bytes;
    }
    if (ct.startsWith('multipart/')) {
      final boundary = resp.headers.contentType?.parameters['boundary'] ?? '';
      if (boundary.isNotEmpty) {
        final marker = utf8.encode('--$boundary');
        var start = _indexOf(bytes, marker);
        while (start >= 0) {
          final headerEnd = _indexOf(
            bytes,
            utf8.encode('\r\n\r\n'),
            start + marker.length,
          );
          if (headerEnd < 0) break;
          final partStart = headerEnd + 4;
          final next = _indexOf(bytes, marker, partStart);
          final partEnd = next < 0 ? bytes.length : next;
          final headerText = utf8.decode(
            bytes.sublist(start + marker.length, headerEnd),
            allowMalformed: true,
          );
          if (headerText.contains('image/')) {
            var end = partEnd;
            while (end > partStart &&
                (bytes[end - 1] == 10 || bytes[end - 1] == 13)) {
              end--;
            }
            return Uint8List.sublistView(bytes, partStart, end);
          }
          start = next;
        }
      }
      return null;
    }
    // JSON 里带 base64
    try {
      final j = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (j is Map) {
        final value = j['result']?['value'] ?? j;
        final encoded = value is Map
            ? (value['base64']?.toString() ?? value['data']?.toString() ?? '')
            : '';
        if (encoded.isNotEmpty) return base64Decode(encoded);
      }
    } catch (_) {}
    // 兜底：看文件头
    if (_looksLikeImage(bytes)) return bytes;
    return null;
  }

  static bool _looksLikeImage(Uint8List b) {
    if (b.length < 4) return false;
    return (b[0] == 0x89 && b[1] == 0x50) || // png
        (b[0] == 0xff && b[1] == 0xd8) || // jpg
        (b[0] == 0x47 && b[1] == 0x49) || // gif
        (b[0] == 0x52 && b[1] == 0x49); // webp(RIFF)
  }

  static int _indexOf(Uint8List data, List<int> pattern, [int from = 0]) {
    if (pattern.isEmpty) return -1;
    outer:
    for (var i = from; i <= data.length - pattern.length; i++) {
      for (var j = 0; j < pattern.length; j++) {
        if (data[i + j] != pattern[j]) continue outer;
      }
      return i;
    }
    return -1;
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
          try {
            ws = await WebSocket.connect(
              wsUri.toString(),
              headers: {'Cookie': _cookie},
            );
          } catch (e) {
            AppLog.info('WebSocket 首次失败：$e');
            // Cookie 过期/地址变化：用 launch token 重新登录后再试一次
            await _login();
            ws = await WebSocket.connect(
              wsUri.toString(),
              headers: {'Cookie': _cookie},
            );
            AppLog.info('重新登录后 WebSocket 成功');
          }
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
          AppLog.info('mux 流异常 endpoint=$endpoint err=$e');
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
