import 'dart:typed_data';

/// 极简 ZIP 写入：只做 store（不压缩），够用于导出日志
///
/// 不引第三方包：结构简单，CRC32 + 本地头 + 中央目录 + EOCD。
class ZipWriter {
  final _files = <({String name, List<int> data})>[];

  void add(String name, List<int> data) => _files.add((name: name, data: data));

  Uint8List build() {
    final out = BytesBuilder();
    final central = BytesBuilder();
    var offset = 0;
    for (final f in _files) {
      final name = f.name.codeUnits;
      final crc = _crc32(f.data);
      final local = ByteData(30);
      local.setUint32(0, 0x04034b50, Endian.little);
      local.setUint16(4, 20, Endian.little);
      local.setUint16(6, 0, Endian.little);
      local.setUint16(8, 0, Endian.little); // store
      local.setUint16(10, 0, Endian.little);
      local.setUint16(12, 0, Endian.little);
      local.setUint32(14, crc, Endian.little);
      local.setUint32(18, f.data.length, Endian.little);
      local.setUint32(22, f.data.length, Endian.little);
      local.setUint16(26, name.length, Endian.little);
      local.setUint16(28, 0, Endian.little);
      out.add(local.buffer.asUint8List());
      out.add(name);
      out.add(f.data);

      final c = ByteData(46);
      c.setUint32(0, 0x02014b50, Endian.little);
      c.setUint16(4, 20, Endian.little);
      c.setUint16(6, 20, Endian.little);
      c.setUint16(8, 0, Endian.little);
      c.setUint16(10, 0, Endian.little);
      c.setUint16(12, 0, Endian.little);
      c.setUint16(14, 0, Endian.little);
      c.setUint32(16, crc, Endian.little);
      c.setUint32(20, f.data.length, Endian.little);
      c.setUint32(24, f.data.length, Endian.little);
      c.setUint16(28, name.length, Endian.little);
      c.setUint16(30, 0, Endian.little);
      c.setUint16(32, 0, Endian.little);
      c.setUint16(34, 0, Endian.little);
      c.setUint16(36, 0, Endian.little);
      c.setUint32(38, 0, Endian.little);
      c.setUint32(42, offset, Endian.little);
      central.add(c.buffer.asUint8List());
      central.add(name);
      offset += 30 + name.length + f.data.length;
    }
    final centralBytes = central.toBytes();
    out.add(centralBytes);
    final eocd = ByteData(22);
    eocd.setUint32(0, 0x06054b50, Endian.little);
    eocd.setUint16(4, 0, Endian.little);
    eocd.setUint16(6, 0, Endian.little);
    eocd.setUint16(8, _files.length, Endian.little);
    eocd.setUint16(10, _files.length, Endian.little);
    eocd.setUint32(12, centralBytes.length, Endian.little);
    eocd.setUint32(16, offset, Endian.little);
    eocd.setUint16(20, 0, Endian.little);
    out.add(eocd.buffer.asUint8List());
    return out.toBytes();
  }

  static int _crc32(List<int> data) {
    var crc = 0xffffffff;
    for (final b in data) {
      crc ^= b;
      for (var i = 0; i < 8; i++) {
        final mask = -(crc & 1);
        crc = (crc >> 1) ^ (0xedb88320 & mask);
      }
    }
    return (~crc) & 0xffffffff;
  }
}
