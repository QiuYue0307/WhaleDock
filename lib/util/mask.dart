/// 对日志或文本中的密钥做脱敏处理，用于对外复制
///
/// 思路是「白名单 + 兜底」：凡是名字里带 key/token/pass/secret/auth 的键值一律打码，
/// 再单独处理 Bearer、URI query 与 PEM 私钥块。只覆盖已知格式（sk-xxx）会漏掉
/// 自建网关、Kimi、GLM 等自定义格式的密钥。
String maskSecrets(String text) {
  var out = text;

  // 1) 已知前缀格式（sk-proj 必须先于 sk- 匹配，否则只会打成 sk-***）
  out = out.replaceAll(RegExp(r'sk-proj-[A-Za-z0-9_\-]{6,}'), 'sk-proj-***');
  out = out.replaceAll(RegExp(r'sk-[A-Za-z0-9_\-]{6,}'), 'sk-***');

  // 2) 键值对兜底：key/token/pass/secret/auth（不区分大小写）。
  //    值支持双引号、单引号、裸值三种写法，整段替换（含空格也不会漏后半截）
  final kv = RegExp(
    '("?[A-Za-z0-9_.\\-]*(?:key|token|pass|secret|auth)[A-Za-z0-9_.\\-]*"?\\s*[:=]\\s*)'
    '("[^"]*"|\'[^\']*\'|[^",\\s}]+)',
    caseSensitive: false,
  );
  out = out.replaceAll(kv, r'$1***');

  // 3) HTTP 头与 Bearer
  out = out.replaceAll(
      RegExp(r'(Bearer\s+)[A-Za-z0-9._\-]+', caseSensitive: false), r'$1***');
  out = out.replaceAll(
      RegExp(r'(x-api-key\s*:\s*)\S+', caseSensitive: false), r'$1***');

  // 4) URI query 里的敏感参数
  out = out.replaceAll(
      RegExp(r'([?&](?:token|key|api_key|apikey|access_token)=)[^&\s]+',
          caseSensitive: false),
      r'$1***');

  // 5) PEM 私钥整块
  out = out.replaceAll(
      RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----'),
      '-----BEGIN PRIVATE KEY-----***-----END PRIVATE KEY-----');

  return out;
}
