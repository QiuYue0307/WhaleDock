import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../model/provider_account.dart';
import '../theme.dart';
import '../util/http.dart';

/// 通用对话页：给没有自带界面的供应商用（OpenAI 兼容接口）
///
/// 有原生 WebUI 的服务（llama-server、Open WebUI 一类）仍然打开它们自己的界面；
/// 这里只负责「只有 API、没有界面」的那一类，版式照官方聊天页来：
/// 左对齐的回答、右对齐的提问、底部输入条、顶部型号与清空。
class ChatPage extends StatefulWidget {
  final ProviderAccount account;
  final String model;

  const ChatPage({super.key, required this.account, this.model = ''});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatMessage {
  _ChatMessage(this.role, this.text);
  final String role; // user / assistant
  String text;
}

class _ChatPageState extends State<ChatPage> {
  final _messages = <_ChatMessage>[];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late String _model = widget.model;
  bool _sending = false;
  String _error = '';

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _jumpToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent + 120,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic);
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    _input.clear();
    setState(() {
      _messages.add(_ChatMessage('user', text));
      _error = '';
      _sending = true;
    });
    final reply = _ChatMessage('assistant', '');
    setState(() => _messages.add(reply));
    _jumpToEnd();

    final client = await newHttpClient();
    try {
      final base = widget.account.baseUrl.endsWith('/')
          ? widget.account.baseUrl.substring(0, widget.account.baseUrl.length - 1)
          : widget.account.baseUrl;
      final req = await client.postUrl(Uri.parse('$base/chat/completions'));
      req.headers.contentType = ContentType.json;
      req.headers.set('Authorization', 'Bearer ${widget.account.apiKey}');
      req.write(jsonEncode({
        'model': _model.isEmpty ? widget.account.provider : _model,
        'stream': true,
        'messages': [
          for (final m in _messages)
            if (m.text.isNotEmpty) {'role': m.role, 'content': m.text},
        ],
      }));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        final body = await resp.transform(utf8.decoder).join();
        setState(() {
          _sending = false;
          _error = '请求失败（HTTP ${resp.statusCode}）：${body.length > 160 ? body.substring(0, 160) : body}';
        });
        return;
      }
      // SSE：逐行读 data: {...}，把增量拼到同一条回答上
      final lines = resp.transform(utf8.decoder).transform(const LineSplitter());
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload == '[DONE]') break;
        try {
          final j = jsonDecode(payload) as Map<String, dynamic>;
          final choices = j['choices'] as List?;
          if (choices == null || choices.isEmpty) continue;
          final delta = (choices.first as Map)['delta'] as Map?;
          final piece = delta?['content'];
          if (piece is String && piece.isNotEmpty) {
            if (!mounted) return;
            setState(() => reply.text += piece);
            _jumpToEnd();
          }
        } catch (_) {
          // 单行不合法就跳过：流里的心跳行不该中断整轮
        }
      }
      if (mounted) setState(() => _sending = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = '无法连接：$e';
      });
    } finally {
      client.close(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.account.name, style: const TextStyle(fontSize: 15)),
            Text(
              _model.isEmpty ? widget.account.provider : _model,
              style: TextStyle(
                  fontSize: 11, color: WhaleColors.textGrey),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '清空对话',
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: _messages.isEmpty
                ? null
                : () => setState(() {
                      _messages.clear();
                      _error = '';
                    }),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Text('发送一句话开始',
                        style: TextStyle(
                            fontSize: 12, color: WhaleColors.textGrey)),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    itemCount: _messages.length,
                    itemBuilder: (context, i) => _bubble(_messages[i]),
                  ),
          ),
          if (_error.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: WhaleColors.danger.withOpacity(0.08),
              child: Text(_error,
                  style: TextStyle(
                      fontSize: 11, color: WhaleColors.danger, height: 1.5)),
            ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              color: WhaleColors.surface,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: '输入消息',
                        isDense: true,
                        border: InputBorder.none,
                      ),
                      style: const TextStyle(fontSize: 13, height: 1.4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.arrow_upward, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bubble(_ChatMessage m) {
    final mine = m.role == 'user';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        constraints: const BoxConstraints(maxWidth: 300),
        decoration: BoxDecoration(
          color: mine ? WhaleColors.blue : WhaleColors.surface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: SelectableText(
          m.text.isEmpty ? '…' : m.text,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: mine ? Colors.white : WhaleColors.textPrimary,
          ),
        ),
      ),
    );
  }
}
