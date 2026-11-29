#!/usr/bin/env python3
"""取出 APK 的签名证书 SHA-256（不依赖 Android SDK）。

用途：CI 里做端到端校验——包必须是用仓库内固定钥匙签的，否则用户无法覆盖安装。
此前的校验只 grep build.gradle 里有没有 signingConfigs，模板自带的
`signingConfig = signingConfigs.debug` 就能让它通过，于是「已接入固定签名」是假绿，
实际每个构建仍用随机 debug 钥匙。

用法：python3 tools/apkcert.py <apk>
输出：证书 DER 的 SHA-256（十六进制），找不到签名时退出码 1
"""
import hashlib
import struct
import sys

MAGIC = b'APK Sig Block 42'
SCHEMES = ((0x7109871a, 'v2'), (0xf05368c0, 'v3'))


def _read_signing_block(f):
    f.seek(0, 2)
    size = f.tell()
    f.seek(max(0, size - 65557))
    tail = f.read()
    pos = tail.rfind(b'PK\x05\x06')
    if pos < 0:
        return None
    eocd = tail[pos:pos + 22]
    cd_off = struct.unpack('<I', eocd[16:20])[0]
    # 尾部结构：块大小(8) + 魔数(16)，魔数紧贴中央目录
    f.seek(cd_off - 16)
    if f.read(16) != MAGIC:
        return None
    f.seek(cd_off - 24)
    block_size = struct.unpack('<Q', f.read(8))[0]
    f.seek(cd_off - block_size - 8)
    f.read(8)
    return f.read(block_size - 8)


def _certs(value):
    """从 v2/v3 的签名块里取出证书 DER 列表"""
    out = []
    signers_len = struct.unpack('<I', value[0:4])[0]
    p = 4
    while p < 4 + signers_len:
        signer_len = struct.unpack('<I', value[p:p + 4])[0]
        sp = p + 4
        signed_len = struct.unpack('<I', value[sp:sp + 4])[0]
        dp = sp + 4
        digests_len = struct.unpack('<I', value[dp:dp + 4])[0]
        cp = dp + 4 + digests_len
        certs_len = struct.unpack('<I', value[cp:cp + 4])[0]
        q = cp + 4
        end = q + certs_len
        while q + 4 <= end:
            clen = struct.unpack('<I', value[q:q + 4])[0]
            out.append(value[q + 4:q + 4 + clen])
            q += 4 + clen
        p += 4 + signer_len
    return out


def cert_sha256(path):
    with open(path, 'rb') as f:
        data = _read_signing_block(f)
    if data is None:
        return None
    i = 0
    while i + 12 <= len(data):
        pair_len = struct.unpack('<Q', data[i:i + 8])[0]
        pid = struct.unpack('<I', data[i + 8:i + 12])[0]
        value = data[i + 12:i + 8 + pair_len]
        for known, _name in SCHEMES:
            if pid == known:
                for der in _certs(value):
                    return hashlib.sha256(der).hexdigest()
        i += 8 + pair_len
    return None


def main(argv):
    if len(argv) < 2:
        print('用法：python3 tools/apkcert.py <apk>')
        return 2
    sha = cert_sha256(argv[1])
    if sha is None:
        print('FAIL: 没有找到 v2/v3 签名块')
        return 1
    print(sha)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
