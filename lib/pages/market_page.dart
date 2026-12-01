import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../container/container_runner.dart';
import '../design/tokens/radius.dart';
import '../model/plugin_catalog.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/task_progress.dart';
import '../util/error_hints.dart';
import '../runner.dart';
import '../util/log_archive.dart';
import 'task_dialog.dart';

/// 排序方式：市场支持按下载量、按星星数
enum MarketSort {
  stars,
  downloads;

  String get key => this == MarketSort.stars ? 'stars' : 'down';
  String get label => this == MarketSort.stars ? '星星数' : '下载量';
  IconData get icon =>
      this == MarketSort.stars ? Icons.star_rounded : Icons.download_rounded;
}

/// 插件市场：一万三千余条目录，按「分类 × 排序」分页取（50 条一页）
///
/// 数据不是整份下载：目录被切成面 50 条的分片（tools/market_slice.py），
/// 滚动到底才请求下一片，加载是真实发生的，首屏不再等十几兆。
class MarketPage extends StatefulWidget {
  /// true：作为选项卡内容嵌入（不要自己的 Scaffold/AppBar）
  final bool embedded;
  const MarketPage({super.key, this.embedded = false});

  @override
  State<MarketPage> createState() => _MarketPageState();
}

class _MarketPageState extends State<MarketPage>
    with SingleTickerProviderStateMixin {
  final _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();

  MarketIndex? _index;
  MarketSort _sort = MarketSort.stars;
  String _catSlug = ''; // 空 = 全部分类
  String _catKey = '';

  List<CatalogPlugin> _items = const [];
  int _scannedPages = 0;

  bool _firstLoading = true;
  bool _moreLoading = false;
  String _err = '';
  String _note = '';

  String _q = '';
  Timer? _debounce;
  int _seq = 0; // 防止旧请求覆盖新结果

  bool _showTop = false;

  /// 当前这一屏是不是本地索引的搜索结果。是的话 _fill 直接返回，
  /// 否则用户一滚到底就会把网络分页数据追加进本地结果，列表跳变/重复。
  bool _localSearch = false;
  bool _catSheetOpen = false;

  /// 分类面板的展开进度：高度、淡入、箭头旋转、按钮底色共用这一条时间线，
  /// 各走各的时长会显得散
  late final AnimationController _catCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final CurvedAnimation _catCurve =
      CurvedAnimation(parent: _catCtrl, curve: Curves.easeOutCubic);

  void _toggleCatSheet() {
    setState(() => _catSheetOpen = !_catSheetOpen);
    if (_catSheetOpen) {
      _catCtrl.forward();
    } else {
      _catCtrl.reverse();
    }
  }

  void _closeCatSheet() {
    if (!_catSheetOpen) return;
    setState(() => _catSheetOpen = false);
    _catCtrl.reverse();
  }

  @override
  void initState() {
    _restorePick();
    super.initState();
    _scroll.addListener(_onScroll);
    _boot();
  }

  @override
  void dispose() {
    _catCtrl.dispose();
    _debounce?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _set => PluginCatalog.setOf(_catSlug, _sort.key);

  int get _totalPages => _index?.pagesOf(_set) ?? 0;

  /// 本地搜索结果是一次性全量，不存在「还有下一页」
  bool get _hasMore => !_localSearch && _scannedPages < _totalPages;

  Future<void> _boot({bool force = false}) async {
    setState(() {
      _firstLoading = true;
      _err = '';
      _note = '';
    });
    final idx = await PluginCatalog.loadIndex(force: force);
    if (!mounted) return;
    if (idx == null) {
      setState(() {
        _firstLoading = false;
        _err = PluginCatalog.lastError;
      });
      return;
    }
    setState(() {
      _index = idx;
      _note = PluginCatalog.lastError;
    });
    // 搜索索引后台取一次：几百 KB，取到之后搜索不再走网络
    PluginCatalog.loadSearchIndex().then((_) {
      if (mounted && _q.trim().isNotEmpty) _reload();
    });
    await _reload();
  }

  /// 换分类 / 换排序 / 改搜索词：从第一页重来
  ///
  /// 搜索词非空且索引已在本地时，直接本地过滤整份目录——不再「一页 50 条往下扫」，
  /// 输入即出结果；索引还没到位时才退回分页扫描。
  Future<void> _reload() async {
    final seq = ++_seq;
    final q = _q.trim();
    if (q.isNotEmpty && PluginCatalog.searchIndexReady) {
      final hits =
          PluginCatalog.searchLocal(q, slug: _catSlug, sortKey: _sort.key);
      if (!mounted || seq != _seq) return;
      setState(() {
        _items = hits;
        _scannedPages = 0;
        _localSearch = true;
        _firstLoading = false;
        _moreLoading = false;
        _err = '';
        _note = hits.isEmpty ? '未找到匹配的插件' : '找到 ${hits.length} 条';
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
      return;
    }
    setState(() {
      _items = const [];
      _scannedPages = 0;
      _localSearch = false;
      _firstLoading = true;
      _err = '';
      _note = '';
      _moreLoading = false;
    });
    // 索引还没到位时，先在「已加载的条目」里即时过滤，给用户一个立刻可见的结果，
    // 不必等整份索引下载完（之前是硬等几十秒的分页扫描）
    if (q.isNotEmpty) {
      final quick = PluginCatalog.filterLoaded(q);
      if (quick.isNotEmpty) {
        setState(() {
          _items = quick;
          _localSearch = true;
          _firstLoading = false;
        });
        if (_scroll.hasClients) _scroll.jumpTo(0);
        return;
      }
    }
    await _fill(seq);
    if (!mounted || seq != _seq) return;
    setState(() => _firstLoading = false);
    // 首屏到位后顺手把下一页预取进来：滚到底时就不用等网络
    _prefetchNext();
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// 预取下一页：不占用滚动状态，失败就算了，真正滚到底时还会再请求
  void _prefetchNext() {
    if (!_hasMore) return;
    final next = _scannedPages + 1;
    final setAt = _set;
    PluginCatalog.loadPage(setAt, next).catchError((_) => null);
  }

  /// 拉下一页并（按搜索词）过滤
  Future<void> _fill(int seq) async {
    if (_localSearch) return;
    if (!_hasMore) return;
    setState(() => _moreLoading = true);
    final page = _scannedPages;
    final list = await PluginCatalog.loadPage(_set, page);
    if (!mounted || seq != _seq) return;
    if (list == null) {
      setState(() {
        _moreLoading = false;
        _err = '无法加载插件列表，请检查网络后重试';
      });
      return;
    }
    final q = _q.trim().toLowerCase();
    final filtered = q.isEmpty
        ? list
        : list
            .where((p) =>
                p.name.toLowerCase().contains(q) ||
                p.owner.toLowerCase().contains(q) ||
                p.description.toLowerCase().contains(q))
            .toList();
    setState(() {
      _scannedPages = page + 1;
      if (filtered.isNotEmpty) {
        _items = [..._items, ...filtered];
      }
      _moreLoading = false;
    });
    // 搜索时继续往后扫，直到攒够一批或扫完（滑到底由 _onScroll 继续）
    if (q.isNotEmpty && _items.length < 60 && _hasMore && _scannedPages < 80) {
      await _fill(seq);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 320 && _hasMore && !_moreLoading) {
      _fill(_seq);
    }
    final top = pos.pixels > 400;
    if (top != _showTop) setState(() => _showTop = top);
  }

  void _onQueryChanged(String v) {
    _q = v;
    setState(() {}); // 让搜索框的清空按钮及时出现
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
  }

  /// 恢复上次的选择：分类与排序都存下来，再进资源页不回到「全部分类」
  Future<void> _restorePick() async {
    final slug = await Store.marketCategory();
    final key = await Store.marketCategoryKey();
    final sort = await Store.marketSort();
    if (!mounted) return;
    if (slug.isEmpty && key.isEmpty) return;
    setState(() {
      _catSlug = slug;
      _catKey = key;
      _sort = MarketSort.values.firstWhere(
        (s) => s.key == sort,
        orElse: () => MarketSort.stars,
      );
    });
    _reload();
  }

  Future<void> _persistPick() =>
      Store.setMarketPick(_catSlug, _catKey, _sort.key);

  void _pickCategory(CatalogCategory? c) {
    setState(() {
      _catSlug = c == null ? '' : c.slug;
      _catKey = c == null ? '' : c.key;
      _catSheetOpen = false;
    });
    _catCtrl.reverse();
    _persistPick();
    _reload();
  }

  void _pickSort(MarketSort s) {
    if (s == _sort) return;
    setState(() => _sort = s);
    _persistPick();
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _body();
    return Scaffold(
      backgroundColor: WhaleColors.bg,
      appBar: AppBar(
        title: const Text('插件市场', style: TextStyle(fontSize: 18)),
      ),
      body: _body(),
    );
  }

  String get _catLabel {
    if (_catSlug.isEmpty) return '全部分类';
    final cats = _index?.categories ?? const <CatalogCategory>[];
    for (final c in cats) {
      if (c.key == _catKey) return c.label;
    }
    return '全部分类';
  }

  Widget _body() {
    return Column(
      children: [
        // 搜索框：白的，不算「空白处」——分类面板开着时点这里不关面板
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.search,
                  onChanged: _onQueryChanged,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: '搜索插件：名字、作者、描述',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              _controller.clear();
                              _onQueryChanged('');
                            },
                          ),
                    filled: true,
                    fillColor: WhaleColors.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '刷新目录',
                onPressed: _firstLoading ? null : () => _boot(force: true),
                icon: const Icon(Icons.refresh, size: 18),
              ),
            ],
          ),
        ),
        // 分类栏：左边当前分类，右边「排序按钮 + 分类按钮」
        // 右缘与搜索框同一 16 留白（dsh-go 页面 gutter：16，见
        // ref/dsh-go/app/lib/ui/theme/shapes.dart:73）；右对齐只以本行右缘为参考，
        // 不再用 Spacer 把按钮甩到另一套坐标系
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Row(
            // 测试按这个 key 量右缘：按钮组必须落在内容区右边界（16 留白）上
            key: const ValueKey('market-filter-row'),
            children: [
              Expanded(
                child: Text(_catLabel,
                    textAlign: TextAlign.start,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w600)),
              ),
              _sortButton(),
              const SizedBox(width: 6),
              _catButton(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
          child: Row(
            children: [
              Text(
                  '共 ${_index?.total ?? 0} 个插件',
                  style: TextStyle(
                      fontSize: 11, color: WhaleColors.textGrey)),
              const Spacer(),
              if (_note.isNotEmpty)
                Text(_note,
                    style: TextStyle(
                        fontSize: 11,
                        color: (_note.startsWith('找到') ||
                                _note.startsWith('未找到'))
                            ? WhaleColors.textGrey
                            : WhaleColors.danger))
              else if (_q.trim().isNotEmpty)
                Text('搜索中',
                    style: TextStyle(
                        fontSize: 11, color: WhaleColors.textGrey)),
            ],
          ),
        ),
        Expanded(child: _listStack()),
      ],
    );
  }

  Widget _sortButton() {
    return PopupMenuButton<MarketSort>(
      tooltip: '排序',
      initialValue: _sort,
      onSelected: _pickSort,
      itemBuilder: (_) => [
        for (final s in MarketSort.values)
          PopupMenuItem<MarketSort>(
            value: s,
            child: Row(
              children: [
                Icon(s.icon, size: 15, color: WhaleColors.blue),
                const SizedBox(width: 8),
                Text(s.label,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            s == _sort ? FontWeight.w700 : FontWeight.w400)),
                if (s == _sort) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check, size: 15, color: WhaleColors.blue),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        key: const ValueKey('market-sort-button'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: WhaleColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: WhaleColors.blue.withOpacity(0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_sort.icon, size: 13, color: WhaleColors.blue),
            const SizedBox(width: 4),
            Text(_sort.label,
                style: TextStyle(fontSize: 11, color: WhaleColors.blue)),
          ],
        ),
      ),
    );
  }

  Widget _catButton() {
    return AnimatedBuilder(
      animation: _catCurve,
      builder: (context, _) {
        final t = _catCurve.value;
        final fg = Color.lerp(WhaleColors.blue, Colors.white, t)!;
        return GestureDetector(
          onTap: _toggleCatSheet,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Color.lerp(WhaleColors.surface, WhaleColors.blue, t),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: WhaleColors.blue.withOpacity(0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.filter_list, size: 14, color: fg),
                const SizedBox(width: 4),
                Text('分类', style: TextStyle(fontSize: 11, color: fg)),
                const SizedBox(width: 2),
                Transform.rotate(
                  angle: 3.14159 * t,
                  child: Icon(Icons.expand_more, size: 14, color: fg),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 列表区层级（用户要求，别再搞反）：
  ///   · 同级页（标题 / 顶部板块 / 搜索框）**不变黑**，照常能点能搜
  ///   · 下面这块「管理插件内容的区域」是一个整页：打开分类下拉时
  ///     **整块压暗（卡片一起暗）+ 完全不能点不能滚**，点哪都只是收起下拉
  ///   · 下拉面板浮在这块之上
  Widget _listStack() {
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            ignoring: _catSheetOpen,
            child: _listArea(),
          ),
        ),
        if (_catSheetOpen)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closeCatSheet,
              child: Container(color: Colors.black.withOpacity(0.55)),
            ),
          ),
        _panelWrap(),
        if (_showTop)
          Positioned(
            right: 16,
            bottom: 16,
            child: FloatingActionButton.small(
              heroTag: 'market_top',
              backgroundColor: WhaleColors.blue,
              foregroundColor: Colors.white,
              onPressed: () => _scroll.hasClients
                  ? _scroll.animateTo(0,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic)
                  : null,
              child: const Icon(Icons.vertical_align_top, size: 18),
            ),
          ),
      ],
    );
  }

  /// 面板常驻在树里，只由 _catCtrl 驱动高度与透明度。
  /// 以前面板是 `if (open)` 才进树，AnimatedSize 没有「从 0 长开」的过程，
  /// 所以看起来还是硬切。
  Widget _panelWrap() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !_catSheetOpen,
        child: SizeTransition(
          sizeFactor: _catCurve,
          axisAlignment: -1,
          child: FadeTransition(
            opacity: _catCurve,
            child: _categoryPanel(),
          ),
        ),
      ),
    );
  }

  Widget _listArea() {
    if (_firstLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.2)),
            SizedBox(height: 10),
            Text('正在加载…',
                style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
          ],
        ),
      );
    }
    if (_err.isNotEmpty && _items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_err,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12, color: WhaleColors.textGrey)),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => _boot(force: true),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text('未找到匹配的插件',
            style: TextStyle(fontSize: 12, color: WhaleColors.textGrey)),
      );
    }
    final extra = _hasMore ? 1 : 0;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position:
              Tween<Offset>(begin: const Offset(0, 0.015), end: Offset.zero)
                  .animate(anim),
          child: child,
        ),
      ),
      child: ListView.builder(
        key: ValueKey('$_catSlug|${_sort.key}'),
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        itemCount: _items.length + extra,
        itemBuilder: (context, i) {
          if (i >= _items.length) return _loadingRow();
          return _RiseIn(
            key: ValueKey('${_catSlug}_${_sort.key}_${_items[i].name}@${_items[i].owner}'),
            index: i,
            child: _tile(_items[i]),
          );
        },
      ),
    );
  }

  Widget _loadingRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 1.8)),
          const SizedBox(width: 8),
          Text(
            _q.trim().isEmpty
                ? '正在加载…'
                : '正在搜索…',
            style: TextStyle(fontSize: 11, color: WhaleColors.textGrey),
          ),
        ],
      ),
    );
  }

  /// 分类面板：整宽、从分类栏下方展开、两列铺满
  Widget _categoryPanel() {
    final cats = _index?.categories ?? const <CatalogCategory>[];
    return Material(
      color: WhaleColors.surface,
      elevation: 6,
      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('选择分类',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const Spacer(),
                GestureDetector(
                  onTap: _closeCatSheet,
                  child: const Icon(Icons.close, size: 16, color: Colors.grey),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _cell('全部分类', '', null),
                    for (final c in cats) _cell(c.label, c.key, c.slug),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cell(String label, String key, String? slug) {
    final sel = (slug ?? '') == _catSlug;
    final w = (MediaQuery.of(context).size.width - 32 - 8) / 2;
    return GestureDetector(
      onTap: () => _pickCategory(slug == null
          ? null
          : CatalogCategory(key: key, zh: label, en: '', slug: slug, count: 0)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: w,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: sel
              ? WhaleColors.blue.withOpacity(0.12)
              : WhaleColors.bg,
          borderRadius: BorderRadius.circular(10),
          border: sel
              ? Border.all(color: WhaleColors.blue.withOpacity(0.45))
              : Border.all(color: WhaleColors.divider),
        ),
        child: Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12,
                color: sel ? WhaleColors.blue : WhaleColors.textPrimary,
                fontWeight: sel ? FontWeight.w600 : FontWeight.w400)),
      ),
    );
  }

  static String _num(int n) {
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}k';
    return '$n';
  }

  Widget _tile(CatalogPlugin p) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: WhaleColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: () => _detail(p),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(p.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.w600)),
                          ),
                          if (p.version.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Text('v${p.version}',
                                  style: TextStyle(
                                      fontSize: 10,
                                      color: WhaleColors.textGrey)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      // 下载量与星星数是重点：比描述和作者都大、都粗
                      Row(
                        children: [
                          Icon(Icons.download_rounded,
                              size: 15, color: WhaleColors.blue),
                          const SizedBox(width: 2),
                          Text(_num(p.downloads),
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w800)),
                          const SizedBox(width: 10),
                          const Icon(Icons.star_rounded,
                              size: 15, color: Color(0xFFF5A623)),
                          const SizedBox(width: 2),
                          Text(_num(p.stars),
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w800)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(p.owner,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 10, color: WhaleColors.textGrey)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        p.description.isEmpty ? '（无描述）' : p.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            height: 1.4,
                            color: WhaleColors.textGrey),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right,
                    size: 18, color: WhaleColors.textGrey.withOpacity(0.6)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _detail(CatalogPlugin p) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 320,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p.owner} · ${_num(p.stars)}★ ${_num(p.downloads)}↓',
                    style: TextStyle(
                        fontSize: 11, color: WhaleColors.textGrey)),
                const SizedBox(height: 8),
                Text(p.description.isEmpty ? '（无描述）' : p.description,
                    style: const TextStyle(fontSize: 12, height: 1.55)),
                const SizedBox(height: 12),
                Text('安装目标',
                    style:
                        TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
                const SizedBox(height: 2),
                SelectableText(p.install, style: const TextStyle(fontSize: 11)),
              ],
            ),
          ),
        ),
        actions: [
          if (p.page.isNotEmpty)
            TextButton(
              onPressed: () => launchUrl(Uri.parse(p.page),
                  mode: LaunchMode.externalApplication),
              child: const Text('打开主页'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _install(p);
            },
            child: const Text('安装'),
          ),
        ],
      ),
    );
  }

  Future<void> _install(CatalogPlugin p) async {
    final target = p.install.isEmpty ? p.name : p.install;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('安装插件', style: TextStyle(fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(target, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              Text('安装过程会写入运行环境，完成后到「已安装插件」启用',
                  style: TextStyle(fontSize: 11, color: WhaleColors.textGrey)),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _doInstall(target);
              },
              child: const Text('开始安装'),
            ),
          ],
        );
      },
    );
  }

  /// 安装插件：过程和结果都要看得见
  ///
  /// 以前只弹一句「正在安装」，失败也只给一句提示，日志页里什么都没有——
  /// 用户既不知道卡在哪，也没法把日志发出来。现在与引擎失败同一套：
  /// 实时输出 + 失败弹窗（原因 + 复制日志）+ 归档进日志页。
  /// 安装目标只允许安全的 npm 包名 / github:owner/repo 形态，
  /// 拒绝任何可被 shell 解释的字符——它会被拼进 bash 命令
  /// 只允许包名/仓库地址里会出现的字符；shell 元字符一律拒绝。
  /// （之前按结构写正则，把合法的 scoped 包和 github: 地址挡在外面）
  static final _installRe = RegExp(r'^[A-Za-z0-9@/:._+~-]+$');

  /// 索引里的 install 可能是 `dsh plugin --profile web add <包名>` 整条命令，
  /// 只取最后一段（真正的包名/仓库地址）再校验
  static String _packageOf(String raw) {
    final t = raw.trim();
    if (!t.contains(' ')) return t;
    final parts = t.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    return parts.isEmpty ? t : parts.last;
  }

  Future<void> _doInstall(String rawTarget) async {
    final target = _packageOf(rawTarget);
    if (!_installRe.hasMatch(target)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('安装目标不合法，已取消'),
        duration: Duration(seconds: 3),
      ));
      return;
    }
    final notifier = ValueNotifier<String>('');
    var closedByUser = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('安装插件', style: TextStyle(fontSize: 16)),
        content: SizedBox(
          height: 220,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TaskProgressPanel(log: notifier),
              const SizedBox(height: 8),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: notifier,
                  builder: (context, v, _) => SingleChildScrollView(
                    child: Text(v.isEmpty ? '准备中…' : v,
                        style: const TextStyle(
                            fontSize: 10.5,
                            fontFamily: 'monospace',
                            height: 1.45)),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              closedByUser = true;
              ContainerRunner.instance.cancel();
              Navigator.of(dlgCtx).pop();
            },
            child: const Text('取消'),
          ),
        ],
      ),
    );
    final r = await ContainerRunner.instance.run(
      'cd "\$FILES_DIR/app-runtime" && bash plugins.sh add "$target"',
      timeout: const Duration(minutes: 10),
      onChunk: (c) => notifier.value += c,
    );
    await LogArchive.save('plugins', 'install', r.output);
    await LogArchive.prune();
    if (!mounted) return;
    // 用户主动取消：不弹失败框（不是错误）
    if (closedByUser) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('已取消安装'),
        duration: Duration(milliseconds: 1500),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    Navigator.of(context).pop();
    final done = r.ok && !r.output.contains('[失败]');
    if (done) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('安装完成，可在「已安装插件」启用'),
        duration: Duration(seconds: 3),
      ));
      return;
    }
    final hint = humanHint(r.output);
    await TaskResultDialog.show(
      context,
      TaskResult(
        ok: false,
        title: '安装失败',
        message: hint.isEmpty ? '安装未完成，日志已保存到「日志」页' : hint,
        log: r.output,
      ),
    );
  }
}

/// 卡片入场：淡入 + 轻微上移，前几行错开一点
class _RiseIn extends StatefulWidget {
  final Widget child;
  final int index;
  const _RiseIn({super.key, required this.child, required this.index});

  @override
  State<_RiseIn> createState() => _RiseInState();
}

class _RiseInState extends State<_RiseIn> {
  bool _shown = false;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    final delay =
        Duration(milliseconds: widget.index < 8 ? widget.index * 28 : 0);
    if (delay == Duration.zero) {
      _shown = true;
    } else {
      _t = Timer(delay, () {
        if (mounted) setState(() => _shown = true);
      });
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(0, 0.06),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
