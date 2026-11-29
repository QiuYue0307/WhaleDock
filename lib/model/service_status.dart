/// 与皮肤层 status.sh 输出完全对应的模型：每个服务一份状态
class ServiceStatus {
  final String id;
  final String name;
  final bool installed;
  final bool running;
  final int pid;
  final int rss;
  final List<int> ports;
  final int size;
  final String marker;

  const ServiceStatus({
    required this.id,
    required this.name,
    required this.installed,
    required this.running,
    required this.pid,
    required this.rss,
    required this.ports,
    required this.size,
    required this.marker,
  });

  factory ServiceStatus.fromJson(Map<String, dynamic> json) {
    return ServiceStatus(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      installed: json['installed'] == true,
      running: json['running'] == true,
      pid: (json['pid'] as num?)?.toInt() ?? 0,
      rss: (json['rss'] as num?)?.toInt() ?? 0,
      ports: (json['ports'] as List?)?.map((e) => (e as num).toInt()).toList() ?? const [],
      size: (json['size'] as num?)?.toInt() ?? 0,
      marker: json['marker'] as String? ?? '',
    );
  }
}

class AppStatus {
  final String provider;
  final String dshVersion;
  final List<ServiceStatus> services;

  const AppStatus({
    required this.provider,
    required this.services,
    this.dshVersion = '',
  });

  factory AppStatus.fromJson(Map<String, dynamic> json) {
    final list = (json['services'] as List?) ?? const [];
    return AppStatus(
      provider: json['provider'] as String? ?? 'lagrange',
      dshVersion: json['dshVersion'] as String? ?? '',
      services: list
          .whereType<Map<String, dynamic>>()
          .map(ServiceStatus.fromJson)
          .toList(),
    );
  }

  ServiceStatus? byId(String id) {
    for (final s in services) {
      if (s.id == id) return s;
    }
    return null;
  }
}
