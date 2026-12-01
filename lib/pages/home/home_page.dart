import 'package:THLRedLook/core/account/hongguo_account_session.dart';
import 'package:THLRedLook/pages/account/account_page.dart';
import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:THLRedLook/utils/theme/app_colors.dart';
import 'package:THLRedLook/pages/settings/js_sources_page.dart';

import 'package:THLRedLook/utils/screen/app_layout.dart';
import 'package:THLRedLook/views/navigation/app_bottom_navigation.dart';
import 'package:THLRedLook/core/bridge/core_bridge.dart';
import 'package:THLRedLook/views/catalog/catalog_filters.dart';
import 'package:THLRedLook/views/browser/catalog_browser.dart';
import 'package:THLRedLook/core/catalog/catalog_sort.dart';
import 'package:THLRedLook/views/catalog/catalog_sort_sheet.dart';
import 'package:THLRedLook/pages/recommendations/recommendations_page.dart';
import 'package:THLRedLook/pages/rankings/rankings_page.dart';
import 'package:THLRedLook/pages/detail/detail_page.dart';
import 'package:THLRedLook/pages/downloads/downloads_page.dart';
import 'package:THLRedLook/core/store/local_store.dart';
import 'package:THLRedLook/models/catalog/models.dart';
import 'package:THLRedLook/views/remote/remote_widgets.dart';
import 'package:THLRedLook/views/common/widgets.dart';
import 'package:THLRedLook/views/common/vip_icon.dart';
import 'package:THLRedLook/pages/settings/settings_page.dart';
import 'package:THLRedLook/pages/about/about_page.dart';
import 'package:THLRedLook/pages/sources/sources_page.dart';
import 'package:THLRedLook/views/sources/source_switcher_sheet.dart';
import 'package:THLRedLook/pages/downloads/batch_download_page.dart';
import 'package:THLRedLook/core/download/batch_downloads.dart';
import 'package:THLRedLook/views/drama/drama_actions.dart';
import 'package:THLRedLook/core/store/saved_library.dart';
import 'package:THLRedLook/views/home/home_selection_bar_view.dart';
import 'package:THLRedLook/views/home/home_search_bar_view.dart';
import 'package:THLRedLook/views/home/home_catalog_view.dart';
import 'package:THLRedLook/views/home/home_app_bar_view.dart';
import 'package:THLRedLook/core/js/js_source_service.dart';
import 'package:THLRedLook/core/feed/video_feed_controller.dart';
import 'package:THLRedLook/pages/feed/video_feed_page.dart';
import 'package:THLRedLook/utils/privacy/privacy_lock_controller.dart';
import 'package:THLRedLook/utils/privacy/privacy_vault_controller.dart';
import 'package:THLRedLook/utils/theme/app_gradients.dart';
import 'package:THLRedLook/views/privacy/vault_password_dialog.dart';
import 'package:THLRedLook/views/privacy/vault_password_setup_dialog.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.repository,
    required this.store,
    this.privacyController,
    this.initialSearchVisible = false,
    this.initialSearchQuery = '',
    this.initialTab = 0,
  });
  final AppRepository repository;
  final LocalStore store;
  final PrivacyLockController? privacyController;
  final bool initialSearchVisible;
  final String initialSearchQuery;
  final int initialTab;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late final _feed = VideoFeedController(widget.repository, widget.store);
  bool _feedFullscreen = false;
  static const _recommendationCategory = 'app:recommendations';
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  late SourceSite _source;
  bool _allSources = false;
  List<Drama> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;
  int _generation = 0;
  int _accountRevision = -1;
  int _tab = 0;
  String _submittedQuery = '';
  final _categorySelections = <String, String>{};
  late final CatalogBrowser _browser;
  bool _searchVisible = false;
  bool _categoriesLoading = false;
  String? _categoriesError;
  int _categoryGeneration = 0;
  final _selectedDramas = <String, Drama>{};
  bool _selectionMode = false;
  bool _showRecommendations = false;
  String _sourceSignature = '';
  bool _catalogLoadScheduled = false;
  bool _switchingSource = false;
  Timer? _resumeTimer;
  bool _appForeground = true;
  bool _lastLoadMore = false;
  bool? _resumeCatalogMore;
  bool _resumeCategories = false;

  List<SourceGroup> get _sourceGroups {
    return SourceGroup.fromSources(widget.store.sources);
  }

  SourceGroup get _group =>
      _sourceGroups.where((group) => group.id == _source.groupId).firstOrNull ??
      SourceGroup(_source.groupId, _source.groupName, [_source]);
  SourceGroup get _searchGroup => SourceGroup(
    'search:all',
    '全部站源',
    widget.store.sources.where((source) => source.onlineSearch).toList(),
  );
  bool get _onlineSearch => _searchGroup.sources.isNotEmpty;
  bool get _searching => _onlineSearch && _search.text.trim().isNotEmpty;
  bool get _searchSuggestions =>
      _searchGroup.sources.any((source) => source.searchSuggestions);
  String get _searchHint {
    final online = _searchGroup.sources;
    if (online.isEmpty) {
      return '搜索短剧';
    }
    return online.length > 1
        ? '搜索全部站源（${online.length} 个）'
        : '搜索${online.single.name}';
  }

  String get _category => _categorySelections[_group.id] ?? '';
  List<CatalogCategory> get _categories => _browser.categories(_group);
  String get _displayCategory => _showRecommendations
      ? _recommendationCategory
      : _group.id == 'hongguo' && _category.isEmpty
      ? _categories.first.id
      : _category;
  List<CatalogCategory> get _displayCategories => _group.id == 'hongguo'
      ? _categories
      : [
          CatalogCategory.all,
          ..._categories.where((entry) => entry.id.isNotEmpty),
        ];

  Future<void> _loadCategories({
    bool force = false,
    bool cacheOnly = false,
  }) async {
    if (!_appForeground) {
      _resumeCategories = true;
      return;
    }
    _resumeCategories = false;
    final generation = ++_categoryGeneration;
    final group = _group;
    setState(() {
      _categoriesLoading = true;
      _categoriesError = null;
    });
    final error = await _browser.loadCategories(
      group,
      force: force,
      cacheOnly: cacheOnly,
    );
    if (!mounted ||
        generation != _categoryGeneration ||
        group.id != _group.id) {
      return;
    }
    setState(() {
      _categoriesLoading = false;
      _categoriesError = error;
    });
    if (!_showRecommendations &&
        !_searching &&
        _category.isNotEmpty &&
        !_categories.any((entry) => entry.id == _category)) {
      _changeCategory(_categories.first.id);
    }
  }

  Future<void> _refreshCatalog() async {
    if (_searching) {
      await _load(force: true);
      return;
    }
    await _loadCategories(force: true);
    if (mounted) await _load(force: true);
  }

  bool get _isSourceInitializing {
    final service = JsSourceService.current;
    if (service == null) return false;
    return !service.initialized || service.loading;
  }

  bool get _hasNoSourcePlugins =>
      !_isSourceInitializing && widget.store.sources.isEmpty;

  /// 站源或配置变更时，同步当前站源与可见站源列表。
  void _sourcesChanged() {
    if (!mounted || _switchingSource) return;
    if (_isSourceInitializing) {
      if (!_loading) {
        setState(() => _loading = true);
      }
      return;
    }
    if (_hasNoSourcePlugins) {
      setState(() {
        _items = [];
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
      });
      return;
    }
    final visible = widget.store.sources;
    final signature = visible.map((site) => site.id).join(',');
    final activeJsId = JsSourceService.current?.activeSourceId ?? '';
    final targetSourceId = visible.any((s) => s.id == widget.store.source)
        ? widget.store.source
        : ((activeJsId.isNotEmpty && visible.any((s) => s.id == activeJsId))
              ? activeJsId
              : (visible.isNotEmpty ? visible.first.id : ''));

    // 当前已处于目标数据源，若可用源列表签名发生变化或之前未加载数据则刷新并重载
    if (_source.id == targetSourceId) {
      if (_resumeCatalogMore != null || _resumeCategories) {
        _resumeAfterBackground();
      }
      if (signature != _sourceSignature || (_items.isEmpty && !_loadingMore)) {
        _sourceSignature = signature;
        setState(() {
          _loading = true;
        });
        _load(useCache: true);
        _loadCategories();
      }
      return;
    }

    final allowed = visible.map((site) => site.id).toSet();

    // 外部发生数据源切换时才平滑过渡
    if (targetSourceId.isNotEmpty &&
        allowed.contains(targetSourceId) &&
        _source.id != targetSourceId) {
      _sourceSignature = signature;
      _changeSource(SourceSite.byId(targetSourceId));
      return;
    }

    if (signature != _sourceSignature) {
      _sourceSignature = signature;
    }
  }

  void _changeGroup(SourceGroup group) {
    if (_group.id != group.id) {
      _changeSource(group.sources.first, allSources: false);
    }
  }

  void _changeCategory(String category) {
    if (category == _recommendationCategory && _group.id == 'hongguo') {
      if (_showRecommendations) return;
      _pauseCatalog();
      setState(() {
        _showRecommendations = true;
        _selectionMode = false;
        _selectedDramas.clear();
        _search.clear();
        _searchVisible = false;
        _submittedQuery = '';
      });
      return;
    }
    if (_category == category && !_showRecommendations) return;
    _debounce?.cancel();
    setState(() {
      _showRecommendations = false;
      _selectionMode = false;
      _selectedDramas.clear();
      _categorySelections[_group.id] = category;
      if (_onlineSearch) {
        _search.clear();
        _submittedQuery = '';
      }
      _hasMore = true;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load(useCache: true);
  }

  void _swipeCategory(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 240) return;
    final categories = _displayCategories;
    final index = categories.indexWhere(
      (entry) => entry.id == _displayCategory,
    );
    final next = index + (velocity < 0 ? 1 : -1);
    if (next >= 0 && next < categories.length) {
      _changeCategory(categories[next].id);
    }
  }

  void _toggleSearch() {
    if (AppLayout.isTelevision(context)) {
      _televisionSearch();
      return;
    }
    if (_showRecommendations) _changeCategory('');
    final hadQuery = _search.text.isNotEmpty;
    setState(() {
      _searchVisible = !_searchVisible;
      if (!_searchVisible) _search.clear();
    });
    if (!_searchVisible && hadQuery) _searchChanged('');
  }

  void _openRankings() {
    _pauseCatalog();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => RankingsScreen(
          repository: widget.repository,
          store: widget.store,
          initialGroup: _source.id,
        ),
      ),
    );
  }

  Future<void> _openSourceSwitcher() async {
    _pauseCatalog();
    final chosen = await showSourceSwitcherSheet(
      context,
      store: widget.store,
      repository: widget.repository,
      currentSource: _source,
    );
    if (chosen != null && mounted) {
      await _changeSource(chosen);
    }
  }

  Future<void> _manageSources() async {
    _pauseCatalog();
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SourcesScreen(
          repository: widget.repository,
          store: widget.store,
          initialSource: _source.id,
        ),
      ),
    );
    if (!mounted) return;
    await _loadCategories();
    if (mounted && (!_onlineSearch || _submittedQuery.isEmpty)) {
      await _load(useCache: true);
    }
  }

  Future<void> _chooseDisplayMode() async {
    final selection = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('界面模式'),
        children: [
          RadioGroup<String>(
            groupValue: widget.store.displayMode,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in const {
                  'auto': '自动识别设备',
                  'television': '电视 / 遥控器',
                  'standard': '手机 / 电脑',
                }.entries)
                  RadioListTile<String>(
                    value: mode.key,
                    autofocus: mode.key == widget.store.displayMode,
                    title: Text(mode.value),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selection != null && mounted) {
      await saveUserChange(
        context,
        () => widget.store.setDisplayMode(selection),
      );
    }
  }

  Future<void> _televisionSearch() async {
    final query = await showDialog<String>(
      context: context,
      builder: (_) => TelevisionSearchDialog(
        initialValue: _search.text,
        title: _searchHint,
        recentSearches: widget.store.recentSearches,
        onCancel: () => unawaited(widget.repository.cancelSuggestions()),
        suggestions: _searchSuggestions ? widget.repository.suggestions : null,
      ),
    );
    if (query != null && mounted) {
      _submitSearch(query);
    }
  }

  void _televisionBack() {
    if (_selectionMode) {
      _cancelSelection();
    } else if (_tab != 0) {
      setState(() => _tab = 0);
    } else if (_search.text.isNotEmpty) {
      _search.clear();
      _searchChanged('');
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialTab != 0) {
      _tab = {2, 5}.contains(widget.initialTab) ? 1 : widget.initialTab;
    }
    if (widget.initialSearchVisible) {
      _searchVisible = true;
      if (widget.initialSearchQuery.isNotEmpty) {
        _search.text = widget.initialSearchQuery;
        _submittedQuery = widget.initialSearchQuery;
      }
    }
    _accountRevision = HongguoAccountSession.shared.revision;
    HongguoAccountSession.shared.addListener(_officialAccountChanged);
    _scroll.addListener(_onCatalogScroll);
    _source = SourceSite.byId(widget.store.source);
    _allSources = widget.store.catalogView.allSources;
    _sourceSignature = widget.store.sources.map((site) => site.id).join(',');
    _browser = CatalogBrowser(widget.repository);
    widget.store.addListener(_sourcesChanged);
    JsSourceService.current?.addListener(_sourcesChanged);
    widget.repository.catalogUpdates.addListener(_metadataChanged);
    if (_isSourceInitializing) {
      _loading = true;
    } else if (!_hasNoSourcePlugins) {
      _load(useCache: true);
      _loadCategories();
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _resumeTimer?.cancel();
    HongguoAccountSession.shared.removeListener(_officialAccountChanged);
    _feed.dispose();
    widget.store.removeListener(_sourcesChanged);
    JsSourceService.current?.removeListener(_sourcesChanged);
    widget.repository.catalogUpdates.removeListener(_metadataChanged);
    _generation++;
    _categoryGeneration++;
    unawaited(_browser.cancel());
    unawaited(widget.repository.cancelSuggestions());
    _debounce?.cancel();
    _search.dispose();
    _scroll.removeListener(_onCatalogScroll);
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (!_appForeground) return;
      _appForeground = false;
      _resumeTimer?.cancel();
      _debounce?.cancel();
      final loadingCatalog = _loading || _loadingMore;
      if (_loading || _loadingMore || _error != null) {
        _resumeCatalogMore = _onlineSearch && _search.text.trim().isNotEmpty
            ? false
            : _lastLoadMore;
      }
      _resumeCategories =
          _resumeCategories || _categoriesLoading || _categoriesError != null;
      _generation++;
      _categoryGeneration++;
      unawaited(_browser.cancel(cancelRequests: loadingCatalog));
      if (_categoriesLoading) {
        unawaited(widget.repository.cancelCategories());
      }
      if (_searchVisible) unawaited(widget.repository.cancelSuggestions());
      setState(() {
        _loading = false;
        _loadingMore = false;
        _categoriesLoading = false;
      });
    } else if (state == AppLifecycleState.resumed && !_appForeground) {
      _appForeground = true;
      _resumeTimer = Timer(const Duration(milliseconds: 400), () {
        _resumeAfterBackground();
      });
    }
  }

  void _resumeAfterBackground() {
    if (!mounted ||
        !_appForeground ||
        _resumeTimer?.isActive == true ||
        widget.store.locked ||
        _isSourceInitializing ||
        _hasNoSourcePlugins ||
        _tab != 0 ||
        _showRecommendations ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final more = _resumeCatalogMore;
    if (_resumeCategories) unawaited(_loadCategories(force: true));
    if (more != null) {
      unawaited(_load(more: more && _hasMore));
    } else {
      _onCatalogScroll();
    }
  }

  void _officialAccountChanged() {
    final revision = HongguoAccountSession.shared.revision;
    if (!mounted || _accountRevision == revision) return;
    _accountRevision = revision;
    unawaited(_refreshCatalog());
    unawaited(_feed.refresh());
  }

  void _onCatalogScroll() {
    if (!mounted || !_appForeground || _resumeTimer?.isActive == true) {
      return;
    }
    if (_resumeCatalogMore != null || _resumeCategories) {
      _resumeAfterBackground();
      return;
    }
    if (_showRecommendations ||
        !_hasMore ||
        _error != null ||
        _tab != 0 ||
        ModalRoute.of(context)?.isCurrent == false ||
        _loading ||
        _loadingMore ||
        !_scroll.hasClients) {
      return;
    }
    final position = _scroll.position;
    final threshold = (position.viewportDimension * 1.5).clamp(320.0, 900.0);
    if (position.extentAfter > threshold || _catalogLoadScheduled) return;
    _catalogLoadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _catalogLoadScheduled = false;
      if (!mounted ||
          !_appForeground ||
          _resumeTimer?.isActive == true ||
          _showRecommendations ||
          !_hasMore ||
          _error != null ||
          _tab != 0 ||
          ModalRoute.of(context)?.isCurrent == false ||
          _loading ||
          _loadingMore ||
          !_scroll.hasClients) {
        return;
      }
      unawaited(_load(more: true));
    });
  }

  void _metadataChanged() {
    final drama = widget.repository.catalogUpdates.latest;
    if (!mounted || drama == null || !widget.store.allowsSource(drama.source)) {
      return;
    }
    _browser.updateDrama(drama);
    setState(() {
      _items = [
        for (final item in _items)
          item.id == drama.id ? item.merge(drama) : item,
      ];
    });
    unawaited(saveUserChange(context, () => widget.store.refreshDrama(drama)));
  }

  Future<void> _load({
    bool more = false,
    bool useCache = false,
    bool force = false,
    bool cacheOnly = false,
  }) async {
    if (_showRecommendations) return;
    if (!_appForeground) {
      _resumeCatalogMore = more;
      return;
    }
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    _resumeCatalogMore = null;
    _lastLoadMore = more;
    final generation = ++_generation;
    final query = _onlineSearch ? _search.text.trim() : '';
    final group = query.isNotEmpty ? _searchGroup : _group;
    setState(() {
      _error = null;
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _loadingMore = false;
        if (query != _submittedQuery) _items = [];
      }
    });
    void accept(
      CatalogPage result, {
      bool cached = false,
      bool partial = false,
    }) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = result.items;
        _hasMore = result.hasMore;
        _submittedQuery = query;
        _loading = partial || cached && !result.fresh;
        _loadingMore = false;
        _error = partial || result.warning.isEmpty ? null : result.warning;
      });
      if (partial) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _generation) return;
        if (_visible.isEmpty &&
            _appForeground &&
            _resumeTimer?.isActive != true &&
            _hasMore &&
            _error == null &&
            !_loading &&
            !_loadingMore &&
            _tab == 0 &&
            ModalRoute.of(context)?.isCurrent != false) {
          unawaited(_load(more: true));
        } else {
          _onCatalogScroll();
        }
      });
      unawaited(
        saveUserChange(context, () => widget.store.refreshDramas(result.items)),
      );
    }

    try {
      final result = await _browser.load(
        group,
        category: query.isEmpty ? _category : '',
        query: query,
        more: more,
        useCache: useCache,
        force: force,
        cacheOnly: cacheOnly,
        onCached: (result) => accept(result, cached: true),
        onPartial: (result) => accept(result, partial: true),
      );
      accept(result);
    } catch (error) {
      if (!mounted || generation != _generation) return;
      final errorStr = error.toString();
      final isCursorExpired =
          errorStr.contains('CURSOR_EXPIRED') ||
          errorStr.contains('MISSING_CURSOR') ||
          errorStr.contains('游标');
      if (isCursorExpired && more) {
        unawaited(_load(more: false, force: true));
        return;
      }
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _changeSource(
    SourceSite source, {
    bool allSources = false,
  }) async {
    if (_source.id == source.id && _allSources == allSources) {
      return;
    }
    if (_switchingSource) return;
    _switchingSource = true;
    _debounce?.cancel();
    _search.clear();
    setState(() {
      _showRecommendations = false;
      _selectionMode = false;
      _selectedDramas.clear();
      _source = source;
      _allSources = allSources;
      _items = [];
      _hasMore = true;
      _loading = true;
      _loadingMore = false;
      _categoriesError = null;
      _submittedQuery = '';
      _error = null;
    });

    try {
      if (widget.store.isPrivateSource(source.id)) {
        widget.store.markPrivateSourceUnlocked(source.id);
      }
      if (widget.store.source != source.id ||
          widget.store.catalogView.allSources != allSources) {
        await saveUserChange(
          context,
          () =>
              widget.store.setCatalogSource(source.id, allSources: allSources),
        );
      }
      try {
        await widget.repository.jsSourceSetActive(source.id);
        if (JsSourceService.current != null &&
            JsSourceService.current!.activeSourceId != source.id) {
          await JsSourceService.current!.switchSource(source.id);
        }
      } catch (_) {}
    } finally {
      if (mounted) {
        _switchingSource = false;
      }
    }

    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
    _load(useCache: true);
    _loadCategories();
  }

  void _searchChanged(String query) {
    _debounce?.cancel();
    _selectionMode = false;
    _selectedDramas.clear();
    if (_onlineSearch && (_loading || _loadingMore)) {
      _generation++;
      unawaited(_browser.cancel());
      _loading = _loadingMore = false;
    }
    setState(() {});
    if (_onlineSearch && query.trim().isEmpty) {
      _debounce = Timer(const Duration(milliseconds: 300), () => _load());
    }
  }

  void _submitSearch(String query) {
    if (_showRecommendations) {
      _showRecommendations = false;
      _categorySelections[_group.id] = '';
    }
    _selectionMode = false;
    _selectedDramas.clear();
    _search.text = query.trim();
    _debounce?.cancel();
    if (_search.text.isNotEmpty) {
      unawaited(
        saveUserChange(
          context,
          () => widget.store.rememberSearch(_search.text),
        ),
      );
    }
    if (_onlineSearch) {
      _load();
    } else {
      setState(() {});
    }
  }

  Future<void> _chooseCatalogView() async {
    final selected = await chooseCatalogView(context, widget.store.catalogView);
    if (selected != null && mounted) {
      await saveUserChange(
        context,
        () => widget.store.setCatalogView(selected),
      );
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _openDrama(Drama drama, {bool resume = false, bool download = false}) {
    _pauseCatalog();
    Navigator.of(context)
        .push<void>(
          MaterialPageRoute<void>(
            builder: (_) => DetailScreen(
              drama: drama,
              repository: widget.repository,
              store: widget.store,
              resumeOnOpen: resume,
              downloadOnOpen: download,
            ),
          ),
        )
        .then((_) => _resumeAfterBackground());
  }

  void _changeTab(int tab) {
    setState(() {
      _tab = tab;
      _selectionMode = false;
      _selectedDramas.clear();
    });
    _resumeAfterBackground();
  }

  void _onNavSelected(int tab) => _changeTab(tab);

  void _cancelSelection() => setState(() {
    _selectionMode = false;
    _selectedDramas.clear();
  });

  void _selectDrama(Drama drama) {
    if (!widget.store.canDownload ||
        !widget.repository.supportsDownloads ||
        !widget.store.allowsSource(drama.source)) {
      return;
    }
    if (!_selectedDramas.containsKey(drama.id) &&
        _selectedDramas.length >= BatchDownloads.maxDramas) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('一次最多选择 50 部短剧，请分批下载')));
      return;
    }
    setState(() {
      _selectionMode = true;
      if (_selectedDramas.remove(drama.id) == null) {
        _selectedDramas[drama.id] = drama;
      }
    });
  }

  void _downloadSelected() {
    if (!widget.store.canDownload || _selectedDramas.isEmpty) return;
    _pauseCatalog();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => BatchDownloadScreen(
          repository: widget.repository,
          store: widget.store,
          dramas: _selectedDramas.values.toList(),
        ),
      ),
    );
  }

  void _dramaActions(Drama drama) => showDramaActions(
    context,
    drama: drama,
    store: widget.store,
    onContinue: () => _openDrama(drama, resume: true),
    onDownload: widget.repository.supportsDownloads && widget.store.canDownload
        ? () => _openDrama(drama, download: true)
        : null,
    onSelect: widget.repository.supportsDownloads && widget.store.canDownload
        ? () => _selectDrama(drama)
        : null,
  );

  Widget _catalogTile(
    Drama drama, {
    FocusNode? focusNode,
    VoidCallback? onFocus,
  }) {
    final following = widget.store.following(drama.id);
    final canSelect =
        widget.store.canDownload && widget.repository.supportsDownloads;
    return DramaTile(
      key: ValueKey(drama.id),
      drama: drama,
      repository: widget.repository,
      subtitle: _searching
          ? '${SourceSite.byId(drama.source).name} · ${drama.displayCategory}'
          : null,
      focusNode: focusNode,
      onFocus: onFocus,
      onTap: () => _selectionMode ? _selectDrama(drama) : _openDrama(drama),
      onLongPress: canSelect ? () => _selectDrama(drama) : null,
      onMore: () => _dramaActions(drama),
      actions: DramaActionButton(
        drama: drama,
        onPressed: () => _dramaActions(drama),
      ),
      selected: _selectionMode ? _selectedDramas.containsKey(drama.id) : null,
      badge: following == null
          ? null
          : '${following.status.label}${following.hasUpdates ? ' · ${following.updateLabel}' : ''}',
    );
  }

  void _pauseCatalog() {
    _debounce?.cancel();
    _generation++;
    unawaited(_browser.cancel());
    unawaited(widget.repository.cancelSuggestions());
    setState(() {
      _loading = false;
      _loadingMore = false;
    });
  }

  void _handleHomeMoreAction(String value) {
    if (value == 'update') {
      _refreshCatalog();
    } else if (value == 'sources') {
      _openSourceSwitcher();
    } else if (value == 'settings') {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => SettingsScreen(
            repository: widget.repository,
            store: widget.store,
            privacyController: widget.privacyController,
          ),
        ),
      );
    } else if (value == 'display') {
      _chooseDisplayMode();
    } else if (value == 'about') {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) =>
              AboutPage(store: widget.store, repository: widget.repository),
        ),
      );
    }
  }

  Future<void> _openJsSourceManagement(
    BuildContext context, {
    bool openNetworkImport = false,
  }) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => JsSourcesPage(
          repository: widget.repository,
          store: widget.store,
          openNetworkImport: openNetworkImport,
        ),
      ),
    );
    if (!mounted) return;
    await _loadCategories(force: true);
    await _load(force: true);
  }

  Future<void> _pickAndImportJsPlugin() async {
    final service = JsSourceService.current;
    if (service == null) return;
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['js'],
      );
      if (file == null || !mounted) return;

      final bytes = await file.readAsBytes();
      final script = utf8.decode(bytes);
      if (script.trim().isEmpty) return;

      final fileName = file.name.endsWith('.js')
          ? file.name
          : '${file.name}.js';
      final ok = await service.importScript(script, fileName);
      if (!mounted) return;
      if (ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('成功导入外部插件：$fileName'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        await _loadCategories(force: true);
        await _load(force: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('插件导入失败，请检查源码是否符合规范'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('导入异常: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Widget _buildInitializingSourceView(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            elevation: 0,
            color: isDark ? AppColors.darkSurface : AppColors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? AppColors.darkBorder : AppColors.greyLight,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 44,
                    height: 44,
                    child: CircularProgressIndicator(
                      strokeWidth: 3.5,
                      color: AppColors.hongguoRed,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    '正在准备短剧数据源...',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '首次启动正在载入精选源并连接数据服务，请稍候片刻',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.grey,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptySourcePluginGuide(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Card(
            elevation: 0,
            color: isDark ? AppColors.darkSurface : AppColors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: isDark ? AppColors.darkBorder : AppColors.greyLight,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: AppColors.hongguoRed.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.extension_rounded,
                      size: 38,
                      color: AppColors.hongguoRed,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '当前未添加数据源插件',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '软件内置官方免费短剧，其他数据源可通过网络合集订阅、JS 直链或本地文件导入。',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.grey,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.hongguoRed,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                        ),
                        onPressed: _pickAndImportJsPlugin,
                        icon: const Icon(Icons.file_open_rounded, size: 18),
                        label: const Text('选择外部 .js 插件'),
                      ),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                        ),
                        onPressed: () => _openJsSourceManagement(
                          context,
                          openNetworkImport: true,
                        ),
                        icon: const Icon(Icons.link_rounded, size: 18),
                        label: const Text('网络订阅导入'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                        onPressed: () => _openJsSourceManagement(context),
                        icon: const Icon(
                          Icons.settings_suggest_rounded,
                          size: 18,
                        ),
                        label: const Text('插件管理'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _supportsVipFilter => false;
  bool get _hideVip => _supportsVipFilter && widget.store.hideVip;

  Future<void> _unlockCurrentPrivateSource() async {
    final vaultController = PrivacyVaultController(widget.store.preferences);
    try {
      bool verified;
      if (!vaultController.hasPassword) {
        verified = await VaultPasswordSetupDialog.show(
          context,
          controller: vaultController,
        );
      } else {
        verified = await VaultPasswordDialog.show(
          context,
          controller: vaultController,
          title: '验证隐私数据源',
          hint: '请输入隐私密码以访问「${_source.name}」',
        );
      }
      if (!verified || !mounted) return;
      widget.store.markPrivateSourceUnlocked(_source.id);
      _loadCategories(force: true);
      _load(force: true);
    } finally {
      vaultController.dispose();
    }
  }

  Widget _buildLockedPrivateSourceView(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.lock_outline_rounded,
              size: 56,
              color: AppColors.hongguoRed,
            ),
            const SizedBox(height: 16),
            Text(
              '「${_source.name}」为隐私数据源',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              '当前会话尚未解锁该隐私数据源，请验证隐私密码或切换至其他数据源。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.grey),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  key: const ValueKey('unlock-private-source-btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.hongguoRed,
                  ),
                  onPressed: _unlockCurrentPrivateSource,
                  icon: const Icon(Icons.lock_open_rounded, size: 18),
                  label: const Text('验证密码进入'),
                ),
                OutlinedButton.icon(
                  onPressed: _openSourceSwitcher,
                  icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                  label: const Text('切换数据源'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Drama> get _visible {
    final query = _search.text.trim().toLowerCase();
    return sortCatalog(
      _items.where((drama) {
        if (!widget.store.allowsSource(drama.source)) return false;
        if (!_searching && !_allSources && drama.source != _source.id) {
          return false;
        }
        if (!_searching &&
            _category.startsWith('local:') &&
            categoryName(drama.category) != _category.substring(6)) {
          return false;
        }
        if (_hideVip && drama.vip) {
          return false;
        }
        return _onlineSearch ||
            query.isEmpty ||
            matchesDramaQuery(drama, query);
      }),
      widget.store.catalogView,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) => LayoutBuilder(
      builder: (context, constraints) {
        final television = AppLayout.isTelevision(context);
        final desktop = constraints.maxWidth >= 840;
        final destinations = [
          (0, Icons.explore_outlined, Icons.explore, '发现'),
          (4, Icons.play_circle_outline, Icons.play_circle, '推荐'),
          (1, Icons.person_outline, Icons.person, '我的'),
          (3, Icons.download_outlined, Icons.download_rounded, '下载'),
          (5, Icons.settings_outlined, Icons.settings_rounded, '设置'),
        ];
        final navIndex = destinations.indexWhere((item) => item.$1 == _tab);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final scaffold = Container(
          decoration: BoxDecoration(
            gradient: isDark ? AppGradients.darkAtmosphere : null,
          ),
          child: Scaffold(
            backgroundColor: AppColors.transparent,
            appBar: _tab == 0
                ? HomeAppBarView(
                    selectionMode: _selectionMode,
                    selectedEmpty: _selectedDramas.isEmpty,
                    tab: _tab,
                    sourceGroups: _sourceGroups,
                    group: _group,
                    showRecommendations: _showRecommendations,
                    searchVisible: _searchVisible,
                    television: television,
                    canDownload: widget.store.canDownload,
                    supportsDownloads: widget.repository.supportsDownloads,
                    supportsSourceManagement:
                        widget.repository.supportsSourceManagement,
                    sourcesEmpty: _hasNoSourcePlugins,
                    loading: _loading || _loadingMore || _categoriesLoading,
                    catalogSortLabel: widget.store.catalogView.sort.label,
                    isSortedOrFiltered:
                        widget.store.catalogView.sort != CatalogSort.source ||
                        widget.store.catalogView.release.isNotEmpty,
                    screenWidth: constraints.maxWidth,
                    onClearSelection: () => setState(_selectedDramas.clear),
                    onCancelSelection: _cancelSelection,
                    onChangeGroup: _changeGroup,
                    onChooseCatalogView: _chooseCatalogView,
                    onOpenRankings: _openRankings,
                    onStartSelection: () =>
                        setState(() => _selectionMode = true),
                    onToggleSearch: _toggleSearch,
                    onRefreshCatalog: _refreshCatalog,
                    onMoreAction: _handleHomeMoreAction,
                    onOpenSourceSwitcher: _openSourceSwitcher,
                  )
                : null,
            body: SafeArea(
              top: false,
              bottom: !_feedFullscreen,
              left: !_feedFullscreen,
              right: !_feedFullscreen,
              child: Row(
                children: [
                  if (television && !_feedFullscreen) ...[
                    SizedBox(
                      width: 164,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 24, 8, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final entry in destinations)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: RemoteButton(
                                  key: ValueKey('tv-nav-${entry.$1}'),
                                  label: entry.$4,
                                  icon: entry.$3,
                                  selected: _tab == entry.$1,
                                  autofocus: entry.$1 == 0,
                                  onPressed: () => _onNavSelected(entry.$1),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const VerticalDivider(width: 1),
                  ] else if (desktop && !_feedFullscreen) ...[
                    NavigationRail(
                      selectedIndex: navIndex,
                      onDestinationSelected: (index) =>
                          _onNavSelected(destinations[index].$1),
                      labelType: NavigationRailLabelType.all,
                      groupAlignment: -.8,
                      destinations: [
                        for (final item in destinations)
                          NavigationRailDestination(
                            icon: Icon(item.$2),
                            selectedIcon: Icon(item.$3),
                            label: Text(item.$4),
                          ),
                      ],
                    ),
                    const VerticalDivider(width: 1, thickness: 1),
                  ],
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Offstage(
                            offstage: _tab == 4,
                            child: _tab == 4
                                ? const SizedBox.shrink()
                                : _tab == 0
                                ? _isSourceInitializing
                                      ? _buildInitializingSourceView(context)
                                      : _hasNoSourcePlugins
                                      ? _buildEmptySourcePluginGuide(context)
                                      : !widget.store.isPrivateSourceUnlocked(
                                          _source.id,
                                        )
                                      ? _buildLockedPrivateSourceView(context)
                                      : _catalog(
                                          selectionInBody:
                                              desktop || television,
                                        )
                                : {1, 2}.contains(_tab)
                                ? AccountScreen(
                                    repository: widget.repository,
                                    store: widget.store,
                                    initialHistory: widget.initialTab == 2,
                                    onOpen: _openDrama,
                                    onOpenSettings: () => _changeTab(5),
                                    localLibraryBuilder: (history) =>
                                        SavedLibrary(
                                          key: ValueKey('my-local-$history'),
                                          repository: widget.repository,
                                          store: widget.store,
                                          history: history,
                                          onOpen: _openDrama,
                                          onContinue: (drama) =>
                                              _openDrama(drama, resume: true),
                                          onDownload:
                                              widget
                                                      .repository
                                                      .supportsDownloads &&
                                                  widget.store.canDownload
                                              ? (drama) => _openDrama(
                                                  drama,
                                                  download: true,
                                                )
                                              : null,
                                        ),
                                  )
                                : _tab == 3
                                ? DownloadsScreen(
                                    repository: widget.repository,
                                    store: widget.store,
                                    embedded: true,
                                  )
                                : _tab == 5
                                ? SettingsScreen(
                                    repository: widget.repository,
                                    store: widget.store,
                                    privacyController: widget.privacyController,
                                    embedded: true,
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                        Positioned.fill(
                          child: Offstage(
                            offstage: _tab != 4,
                            child: TickerMode(
                              enabled: _tab == 4,
                              child: VideoFeedScreen(
                                key: const ValueKey('home-video-feed'),
                                controller: _feed,
                                active: _tab == 4,
                                onFullscreenChanged: (value) {
                                  if (mounted && _feedFullscreen != value) {
                                    setState(() => _feedFullscreen = value);
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: desktop || television || _feedFullscreen
                ? null
                : _selectionMode
                ? _selectionBar()
                : AppBottomNavigation(
                    selectedIndex: navIndex,
                    onDestinationSelected: (index) =>
                        _onNavSelected(destinations[index].$1),
                    destinations: [
                      for (final item in destinations)
                        NavigationDestination(
                          icon: Icon(item.$2),
                          selectedIcon: Icon(item.$3),
                          label: item.$4,
                        ),
                    ],
                  ),
          ),
        );
        if (!television && !_selectionMode) return scaffold;
        return PopScope(
          canPop:
              !_selectionMode &&
              (!television || _tab == 0 && _search.text.isEmpty),
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) _televisionBack();
          },
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(context).maybePop(),
              const SingleActivator(LogicalKeyboardKey.goBack): () =>
                  Navigator.of(context).maybePop(),
            },
            child: scaffold,
          ),
        );
      },
    ),
  );

  Widget _catalog({required bool selectionInBody}) {
    final items = _visible;
    final television = AppLayout.isTelevision(context);
    return Column(
      children: [
        if (_searchVisible && !television)
          HomeSearchBarView(
            groupId: _searchGroup.id,
            controller: _search,
            hint: _searchHint,
            suggestions: _searchSuggestions
                ? widget.repository.suggestions
                : null,
            recentSearches: widget.store.recentSearches,
            onChanged: _searchChanged,
            onCancelSuggestions: () =>
                unawaited(widget.repository.cancelSuggestions()),
            onSearch: _submitSearch,
            onClearRecentSearches: () =>
                saveUserChange(context, widget.store.clearRecentSearches),
          ),
        CatalogFilters(
          key: ValueKey('filters-${_group.id}'),
          categories: _searching
              ? const [CatalogCategory('search:all', '全部站源')]
              : _displayCategories,
          category: _searching ? 'search:all' : _displayCategory,
          error: _searching ? null : _categoriesError,
          onCategory: (category) {
            if (!_searching) _changeCategory(category);
          },
          onRetry: () => _loadCategories(force: true),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_supportsVipFilter)
                IconButton(
                  tooltip: widget.store.hideVip ? 'VIP：隐藏' : 'VIP：显示',
                  onPressed: () => saveUserChange(
                    context,
                    () => widget.store.setHideVip(!widget.store.hideVip),
                  ),
                  icon: VipIcon(hidden: widget.store.hideVip),
                ),
            ],
          ),
        ),
        if (_showRecommendations)
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: television ? null : _swipeCategory,
              child: RecommendationsScreen(
                repository: widget.repository,
                store: widget.store,
                embedded: true,
              ),
            ),
          )
        else ...[
          if (_loading && _items.isNotEmpty)
            const LinearProgressIndicator(minHeight: 2),
          if (_error != null && _items.isNotEmpty)
            Material(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16),
                      onPressed: () => setState(() => _error = null),
                      tooltip: '关闭提示',
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: HomeCatalogView(
              items: items,
              loading: _loading || _categoriesLoading || _isSourceInitializing,
              loadingMore: _loadingMore,
              hasMore: _hasMore,
              error: _error,
              hideVip: _hideVip,
              television: television,
              scrollController: _scroll,
              supportsSourceManagement:
                  widget.repository.supportsSourceManagement,
              sourcesCount: widget.store.sources.length,
              canLoadMore:
                  _hasMore &&
                  !_loadingMore &&
                  (!_onlineSearch ||
                      _search.text.isEmpty ||
                      _searchGroup.sources.any((source) => source.pagedSearch)),
              gridKey:
                  'catalog-${_searching ? _searchGroup.id : _group.id}-$_category-$_submittedQuery',
              tvGridKey: _searching ? _searchGroup.id : _group.id,
              loadingMessage: _search.text.trim().isNotEmpty
                  ? '正在搜索相关短剧...'
                  : (_category.isNotEmpty ? '正在获取分类短剧...' : '正在加载精选短剧...'),
              loadingHint: '数据加载中，请稍候片刻',
              onRetryLoad: () => _load(force: true),
              onLoadMore: () => _load(more: true),
              onPrefetch: _onCatalogScroll,
              onRefresh: _refreshCatalog,
              onManageSources: _manageSources,
              onSwipeCategory: _searching ? null : _swipeCategory,
              tileBuilder: _catalogTile,
            ),
          ),
          if (_selectionMode && selectionInBody)
            _selectionBar(safeBottom: false),
        ],
      ],
    );
  }

  Widget _selectionBar({bool safeBottom = true}) {
    return HomeSelectionBarView(
      selectedCount: _selectedDramas.length,
      onDownloadSelected: _downloadSelected,
      safeBottom: safeBottom,
    );
  }
}
