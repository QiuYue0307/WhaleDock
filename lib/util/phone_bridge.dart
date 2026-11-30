import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../container/runtime_env.dart';
import 'phone_control.dart';

/// 引擎侧工具插件与本机无障碍服务之间的桥
///
/// 插件（@whaledock/tool-phone）读 $HOME/.whaledock/phone_bridge 拿到端口与口令，
/// 再调用只监听 127.0.0.1 的接口。桥本身不联网、不做任何授权判断之外的转发；
/// 关闭开关即停服并删除口令文件，插件随后调用会失败。
class PhoneBridge {
  static HttpServer? _server;
  static String _token = '';
  static String _marker = '';

  static bool get running => _server != null;

  static Future<bool> start() async {
    if (_server != null) return true;
    if (!await PhoneControl.ready()) return false;
    try {
      final home = await RuntimeEnv.instance.homePath();
      _token = _randomToken();
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server!.listen(_handle, onError: (_) {});
      final stateDir = Directory('$home/.whaledock');
      await stateDir.create(recursive: true);
      _marker = '${stateDir.path}/phone_bridge';
      await File(
        _marker,
      ).writeAsString(jsonEncode({'port': _server!.port, 'token': _token}));
      return true;
    } catch (_) {
      await stop();
      return false;
    }
  }

  static Future<void> stop() async {
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
    if (_marker.isNotEmpty) {
      try {
        await File(_marker).delete();
      } catch (_) {}
      _marker = '';
    }
  }

  static String _randomToken() {
    final r = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static void _handle(HttpRequest req) async {
    req.response.headers.contentType = ContentType.json;
    Future<void> out(Map<String, dynamic> body, {int status = 200}) async {
      req.response.statusCode = status;
      req.response.write(jsonEncode(body));
      await req.response.close();
    }

    if (req.headers.value('X-Whaledock-Token') != _token) {
      await out({'ok': false, 'error': 'unauthorized'}, status: 401);
      return;
    }
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/screen') {
        final text = await PhoneControl.screen();
        await out({'ok': true, 'screen': text});
        return;
      }
      if (req.method == 'POST' &&
          (path == '/tap' ||
              path == '/swipe' ||
              path == '/global' ||
              path == '/type')) {
        final body = await utf8.decoder.bind(req).join();
        final args = body.isEmpty
            ? <String, dynamic>{}
            : (jsonDecode(body) as Map<String, dynamic>);
        bool ok;
        switch (path) {
          case '/tap':
            ok = await PhoneControl.tap(
              (args['x'] as num?)?.toDouble() ?? 0,
              (args['y'] as num?)?.toDouble() ?? 0,
            );
          case '/swipe':
            ok = await PhoneControl.swipe(
              (args['x1'] as num?)?.toDouble() ?? 0,
              (args['y1'] as num?)?.toDouble() ?? 0,
              (args['x2'] as num?)?.toDouble() ?? 0,
              (args['y2'] as num?)?.toDouble() ?? 0,
            );
          case '/global':
            ok = await PhoneControl.global(
              args['action']?.toString() ?? 'back',
            );
          default:
            ok = await PhoneControl.typeText(args['text']?.toString() ?? '');
        }
        await out({'ok': ok});
        return;
      }
      await out({'ok': false, 'error': 'not found'}, status: 404);
    } catch (e) {
      await out({'ok': false, 'error': '$e'}, status: 500);
    }
  }
}
