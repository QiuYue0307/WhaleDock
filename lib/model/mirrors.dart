/// GitHub 镜像列表（取自皮肤层配置）
class Mirror {
  final String label;
  final String value;
  const Mirror(this.label, this.value);
}

/// 2026-11-24 实测（用 raw.githubusercontent 上的真实文件逐个拉取校验内容）：
/// 只有能拿到正确内容的才留在「直连」之后，拿不到的一律下架——
/// 留着一堆连不上的选项，等于用户每次都要试错
const kMirrors = <Mirror>[
  Mirror('直连', ''),
  Mirror('gh-proxy.com', 'https://gh-proxy.com'),
  Mirror('ghproxy.net', 'https://ghproxy.net'),
  Mirror('gh-proxy.org', 'https://gh-proxy.org'),
  Mirror('github.boki.moe', 'https://github.boki.moe'),
  Mirror('gh.dpik.top', 'https://gh.dpik.top'),
];

/// QQ 协议端定义
class ProtocolEngine {
  final String id;
  final String name;
  final String summary;
  final bool needsQQ;
  final int? webuiPort;
  final String status;
  const ProtocolEngine({
    required this.id,
    required this.name,
    required this.summary,
    required this.needsQQ,
    this.webuiPort,
    this.status = 'ok',
  });
}

const kEngines = <ProtocolEngine>[
  ProtocolEngine(
    id: 'lagrange',
    name: 'Lagrange',
    summary: '纯协议实现，不需要 QQ 客户端',
    needsQQ: false,
    status: 'ok',
  ),
  ProtocolEngine(
    id: 'llbot',
    name: 'LLBot',
    summary: 'NTQQ 注入，需要 QQ 客户端',
    needsQQ: true,
    status: 'ok',
  ),
  ProtocolEngine(
    id: 'napcat',
    name: 'NapCat',
    summary: '功能最全，上游已停止维护',
    needsQQ: true,
    webuiPort: 6099,
    status: 'archived',
  ),
  ProtocolEngine(
    id: 'snowluma',
    name: 'SnowLuma',
    summary: '自带 WebUI，上游已转私有',
    needsQQ: true,
    webuiPort: 5099,
    status: 'private',
  ),
];

/// npm 下载源：安装 DSH 依赖时使用。官方源国内可直连，列出的国内源供网络受限时切换
const kNpmRegistries = <Mirror>[
  Mirror('阿里 npmmirror', 'https://registry.npmmirror.com'),
  Mirror('腾讯云', 'https://mirrors.cloud.tencent.com/npm/'),
  Mirror('华为云', 'https://repo.huaweicloud.com/repository/npm/'),
  Mirror('官方 npmjs', 'https://registry.npmjs.org'),
];
