import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../util/http.dart';

/// 插件目录里的一条记录
///
/// 字段和远端分页数据的短键一一对应（n/o/c/u/p/i/v/d/s/w）——
/// 分页数据由 tools/market_slice.py 从上游 18MB 的全量 plugins.json 切出来，
/// 切成「分类 × 排序」的 50 条一页，放在公开仓 QiuYue0307/WhaleDock-market。
class CatalogPlugin {
  final String name;
  final String owner;
  final String category;
  final String url;
  final String page;
  final String install; // 安装目标（npm 包名或 github:owner/repo）
  final String version;
  final String description;
  final int stars;
  final int downloads;

  const CatalogPlugin({
    required this.name,
    required this.owner,
    required this.category,
    required this.url,
    required this.page,
    required this.install,
    required this.version,
    required this.description,
    required this.stars,
    required this.downloads,
  });

  static CatalogPlugin? fromCompact(Map<String, dynamic> j) {
    final name = j['n']?.toString() ?? '';
    if (name.isEmpty) return null;
    return CatalogPlugin(
      name: name,
      owner: j['o']?.toString() ?? '',
      category: j['c']?.toString() ?? '',
      url: j['u']?.toString() ?? '',
      page: j['p']?.toString() ?? '',
      install: j['i']?.toString() ?? name,
      version: j['v']?.toString() ?? '',
      description: j['d']?.toString() ?? '',
      stars: (j['s'] as num?)?.toInt() ?? 0,
      downloads: (j['w'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 目录里的一个分类
class CatalogCategory {
  final String key;
  final String zh;
  final String en;
  final String slug;
  final int count;

  const CatalogCategory({
    required this.key,
    required this.zh,
    required this.en,
    required this.slug,
    required this.count,
  });

  String get label => zh.isNotEmpty ? zh : (en.isNotEmpty ? en : key);
}

/// index.json：目录版本、分页大小、分类表、每个集合的页数
class MarketIndex {
  final String version;
  final int pageSize;
  final int total;
  final List<CatalogCategory> categories;
  final Map<String, int> pages; // set -> 页数

  const MarketIndex({
    required this.version,
    required this.pageSize,
    required this.total,
    required this.categories,
    required this.pages,
  });

  int pagesOf(String set) => pages[set] ?? 0;

  static MarketIndex? parse(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return null;
      final cats = <CatalogCategory>[];
      final rawCats = j['categories'];
      if (rawCats is List) {
        for (final o in rawCats) {
          if (o is! Map) continue;
          cats.add(CatalogCategory(
            key: o['key']?.toString() ?? '',
            zh: o['zh']?.toString() ?? '',
            en: o['en']?.toString() ?? '',
            slug: o['slug']?.toString() ?? '',
            count: (o['count'] as num?)?.toInt() ?? 0,
          ));
        }
      }
      final pages = <String, int>{};
      final rawSets = j['sets'];
      if (rawSets is Map) {
        rawSets.forEach((k, v) {
          if (v is Map) {
            pages[k.toString()] = (v['pages'] as num?)?.toInt() ?? 0;
          }
        });
      }
      return MarketIndex(
        version: j['version']?.toString() ?? '',
        pageSize: (j['pageSize'] as num?)?.toInt() ?? 50,
        total: (j['total'] as num?)?.toInt() ?? 0,
        categories: cats,
        pages: pages,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 插件市场数据源：按页取，不再整份下载
///
/// 上游（awesome-dsh-plugin / dsh-plugin-catalog）只有一份 18.6MB 的全量
/// plugins.json，没有分页接口；整份下完再解码在手机上首开要好几秒，
/// 而且数据一次全在内存里，翻页没有任何"加载"的实感。
/// 所以目录提前切成面 50 条的分片（见 tools/market_slice.py），
/// App 滑到第几页才请求第几片；每页约 26KB。
class PluginCatalog {
  PluginCatalog._();

  static const cdnBase =
      'https://cdn.jsdelivr.net/gh/QiuYue0307/WhaleDock-market@main';
  static const rawBase =
      'https://raw.githubusercontent.com/QiuYue0307/WhaleDock-market/main';

  static const _indexKey = 'market_index_v1';
  static const _pageKeyPrefix = 'market_page_v1_';

  static MarketIndex? _index;
  static final Map<String, List<CatalogPlugin>> _cache = {};
  static String lastError = '';

  static MarketIndex? get index => _index;

  /// 集合 id：分类 slug + 排序。空分类 = all
  static String setOf(String slug, String sort) =>
      '${slug.isEmpty ? 'all' : slug}__$sort';

  static Future<MarketIndex?> loadIndex({bool force = false}) async {
    if (_index != null && !force) return _index;
    lastError = '';
    final prefs = await SharedPreferences.getInstance();
    if (!force) {
      // 先吃本地缓存的索引：进页面 0 等待，网络在后台静默刷新
      final cachedRaw = prefs.getString(_indexKey);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final cachedIdx = MarketIndex.parse(cachedRaw);
        if (cachedIdx != null) {
          _index = cachedIdx;
          _refreshIndexQuietly();
          return cachedIdx;
        }
      }
    }
    final text = await _getText('index.json');
    if (text != null) {
      final idx = MarketIndex.parse(text);
      if (idx != null) {
        _index = idx;
        final p = await SharedPreferences.getInstance();
        await p.setString(_indexKey, text);
        return idx;
      }
    }
    // 离线：用上次缓存的索引
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_indexKey);
    if (raw != null && raw.isNotEmpty) {
      final idx = MarketIndex.parse(raw);
      if (idx != null) {
        _index = idx;
        lastError = '离线：显示上次缓存的目录';
        return idx;
      }
    }
    lastError = '目录拉取失败，请检查网络后重试';
    return null;
  }

  // ---- 本地搜索索引 ----
  //
  // 搜索不走「翻页下载再过滤」：那等于用网络请求模拟搜索，一搜就串行发几十个请求。
  // 这里改为一次性拿到 search.json（只含检索字段，百 KB 级），之后本地过滤，
  // 查询是毫秒级；输入侧再配 300ms 防抖，输入过程不会发起请求。
  static const _searchKey = 'market_search_v1';
  static List<List<dynamic>>? _search;

  static Future<List<List<dynamic>>?> loadSearchIndex() async {
    if (_search != null) return _search;
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(_searchKey);
    if (cached != null && cached.isNotEmpty) {
      final m = _parseSearch(cached);
      if (m != null) {
        _search = m;
        _refreshSearchQuietly();
        return m;
      }
    }
    final text = await _getText('search.json');
    if (text == null) return _search;
    final m = _parseSearch(text);
    if (m != null) {
      _search = m;
      await prefs.setString(_searchKey, text);
    }
    return _search;
  }

  static Future<void> _refreshSearchQuietly() async {
    final text = await _getText('search.json');
    if (text == null) return;
    final m = _parseSearch(text);
    if (m == null) return;
    _search = m;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_searchKey, text);
  }

  static List<List<dynamic>>? _parseSearch(String raw) {
    try {
      final m = jsonDecode(raw);
      if (m is! List) return null;
      final out = <List<dynamic>>[];
      for (final e in m) {
        if (e is! List) continue;
        out.add(e.cast<dynamic>());
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// 本地搜索：名字 / 作者 / 描述全字匹配，可带分类与排序。
  ///
  /// 字段解析一律无异常地做（tryParse / toString），上游字段类型不一致时
  /// 宁可缺一项也不能让整次搜索崩掉。
  static List<CatalogPlugin> searchLocal(
    String query, {
    String slug = '',
    String sortKey = 'stars',
    int limit = 200,
  }) {
    final m = _search;
    final q = query.trim().toLowerCase();
    if (m == null || q.isEmpty) return const [];
    final hits = <CatalogPlugin>[];
    for (final v in m) {
      if (v.isEmpty) continue;
      final name = v[0].toString();
      final owner = v.length > 1 ? v[1].toString() : '';
      final desc = v.length > 7 ? v[7].toString() : '';
      final cat = v.length > 2 ? v[2].toString() : '';
      final stars = v.length > 3 ? (num.tryParse(v[3].toString()) ?? 0).toInt() : 0;
      final downloads = v.length > 4 ? (num.tryParse(v[4].toString()) ?? 0).toInt() : 0;
      if (name.toLowerCase().contains(q) ||
          owner.toLowerCase().contains(q) ||
          desc.toLowerCase().contains(q)) {
        if (slug.isNotEmpty && cat != slug) continue;
        hits.add(CatalogPlugin(
          name: name,
          owner: owner,
          category: cat,
          url: '',
          page: v.length > 6 ? v[6].toString() : '',
          install: v.length > 5 ? v[5].toString() : name,
          version: '',
          description: desc,
          stars: stars,
          downloads: downloads,
        ));
      }
    }
    if (sortKey == 'down') {
      hits.sort((a, b) => b.downloads.compareTo(a.downloads));
    } else {
      hits.sort((a, b) => b.stars.compareTo(a.stars));
    }
    return hits.length > limit ? hits.sublist(0, limit) : hits;
  }

  static bool get searchIndexReady => _search != null;

  /// 索引没到位时的兜底：只在已加载过的分页里过滤，0 网络、立即出结果
  static List<CatalogPlugin> filterLoaded(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final out = <CatalogPlugin>[];
    for (final page in _cache.values) {
      for (final p in page) {
        if (p.name.toLowerCase().contains(q) ||
            p.owner.toLowerCase().contains(q) ||
            p.description.toLowerCase().contains(q)) {
          out.add(p);
        }
      }
    }
    out.sort((a, b) => b.stars.compareTo(a.stars));
    return out.length > 200 ? out.sublist(0, 200) : out;
  }

  /// 取某集合的第 page 页（从 0 开始）
  static Future<List<CatalogPlugin>?> loadPage(
    String set,
    int page, {
    bool force = false,
  }) async {
    final key = '$set#$page';
    final hit = _cache[key];
    if (hit != null && !force) return hit;
    final text =
        await _getText('d/$set/p${page.toString().padLeft(4, '0')}.json');
    if (text != null) {
      final list = _parsePage(text);
      if (list != null) {
        _cache[key] = list;
        final p = await SharedPreferences.getInstance();
        // 只给前两页落盘，离线时至少能看个开头
        if (page < 2) await p.setString('$_pageKeyPrefix$key', text);
        return list;
      }
    }
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('$_pageKeyPrefix$key');
    if (raw != null && raw.isNotEmpty) {
      final list = _parsePage(raw);
      if (list != null) return list;
    }
    return null;
  }

  static List<CatalogPlugin>? _parsePage(String raw) {
    try {
      final j = jsonDecode(raw);
      if (j is! List) return null;
      final out = <CatalogPlugin>[];
      for (final o in j) {
        if (o is! Map) continue;
        final p = CatalogPlugin.fromCompact(Map<String, dynamic>.from(o));
        if (p != null) out.add(p);
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// jsDelivr 优先，失败退回 raw.githubusercontent（两者内容相同）
  /// 后台静默刷新索引（拿不到就算了，界面不打扰）
  static void _refreshIndexQuietly() {
    _getText('index.json').then((text) {
      if (text == null) return;
      final idx = MarketIndex.parse(text);
      if (idx == null) return;
      _index = idx;
      SharedPreferences.getInstance().then((p) => p.setString(_indexKey, text));
    });
  }

  /// 两个源**同时**发，取先成功的那一个。
  ///
  /// 注意不能用 Future.any：它会取「先完成」的那个，而先完成的很可能是
  /// 先失败的一方（cdn 404/超时），另一个正在成功返回的会被一起丢掉——
  /// 双源容错反而变成「互相毒害」，表现为市场随机加载失败、刷新没反应。
  /// 这里是「先成功者胜，全败才返回 null」。
  static Future<String?> _getText(String rel) async {
    final done = Completer<String?>();
    var pending = 2;
    var failed = 0;
    void complete(String? v) {
      if (!done.isCompleted) done.complete(v);
    }
    for (final base in const [cdnBase, rawBase]) {
      _one('$base/$rel').then((v) {
        complete(v);
      }).catchError((_) {
        failed++;
        pending--;
        if (pending == 0) complete(null);
      });
    }
    return done.future;
  }

  static Future<String?> _one(String url) async {
    final client = await newHttpClient();
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 8));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        throw StateError('http ${resp.statusCode}');
      }
      return await resp.transform(utf8.decoder).join();
    } finally {
      client.close();
    }
  }
}
