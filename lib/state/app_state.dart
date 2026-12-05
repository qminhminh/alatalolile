import 'package:flutter/foundation.dart';

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/movie_repository.dart';
import '../models/movie.dart';

class AppState extends ChangeNotifier {
  AppState(this.repository);
  final MovieRepository repository;
  MovieApiSource get source => repository.source;
  List<Movie> movies = const [];
  Map<String, List<Movie>> sections = const {};
  bool loading = false;
  String? error;
  String activeTitle = 'Phim mới cập nhật';
  String? activeSlug;
  int currentPage = 1;
  int totalPages = 1;
  List<Map<String, String>> categories = const [];
  List<Map<String, String>> countries = const [];
  String sortField = 'modified.time';
  String sortType = 'desc';
  String? language, category, country;
  String searchKeyword = '';
  bool hasActiveFilters = false;
  int? year;
  final List<Movie> favorites = [];
  int _requestId = 0;
  bool _disposed = false;

  Future<void> switchSource(MovieApiSource value) async {
    repository.setSource(value);
    categories = countries = const [];
    await Future.wait([loadLatest(), loadFavorites()]);
  }

  String get _favoritesKey => 'favorite_movies_${repository.source.name}';

  Future<void> loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    final raw =
        prefs.getStringList(_favoritesKey) ??
        (repository.source == MovieApiSource.kkphim
            ? prefs.getStringList('favorite_movies') ?? const []
            : const []);
    favorites
      ..clear()
      ..addAll(
        raw.map(
          (item) => Movie.fromJson(jsonDecode(item) as Map<String, dynamic>),
        ),
      );
    notifyListeners();
  }

  Future<void> toggleFavorite(Movie movie) async {
    final index = favorites.indexWhere((item) => item.slug == movie.slug);
    if (index >= 0) {
      favorites.removeAt(index);
    } else {
      favorites.add(movie);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _favoritesKey,
      favorites
          .map(
            (item) => jsonEncode({
              'slug': item.slug,
              'name': item.name,
              'origin_name': item.original,
              'poster_url': item.poster,
              'thumb_url': item.thumb,
              'year': item.year,
              'episode_current': item.episode,
              'quality': item.quality,
              'time': item.time,
              'category': item.categories,
            }),
          )
          .toList(),
    );
    notifyListeners();
  }

  bool isFavorite(String slug) => favorites.any((item) => item.slug == slug);

  Future<void> selectFavorites() async {
    final requestId = ++_requestId;
    activeTitle = 'Phim yêu thích';
    activeSlug = null;
    loading = false;
    error = null;
    await loadFavorites();
    if (requestId != _requestId) return;
    movies = List.unmodifiable(favorites);
    notifyListeners();
  }

  Future<void> loadLatest() async {
    activeTitle = 'Phim mới cập nhật';
    activeSlug = null;
    currentPage = 1;
    hasActiveFilters = false;
    final requestId = ++_requestId;
    loading = true;
    error = null;
    notifyListeners();
    final options = _loadOptions(source);
    try {
      final results = await Future.wait([
        repository.latest(),
        repository.category('phim-le'),
        repository.category('phim-bo'),
        repository.category('tv-shows'),
        repository.category('hoat-hinh'),
        repository.category('phim-vietsub'),
        repository.category('phim-thuyet-minh'),
        repository.category('phim-long-tieng'),
      ]);
      if (requestId != _requestId) return;
      movies = results.first.movies;
      totalPages = results.first.totalPages;
      sections = {
        'Phim mới cập nhật': results[0].movies,
        'Phim lẻ': results[1].movies,
        'Phim bộ': results[2].movies,
        'TV Shows': results[3].movies,
        'Hoạt hình': results[4].movies,
        'Việt sub': results[5].movies,
        'Thuyết minh': results[6].movies,
        'Lồng tiếng': results[7].movies,
      };
    } catch (_) {
      if (requestId == _requestId) {
        error = 'Không thể tải danh sách phim. Vui lòng thử lại.';
      }
    } finally {
      if (requestId == _requestId) {
        loading = false;
        notifyListeners();
      }
    }
    await options;
  }

  Future<void> _loadOptions(MovieApiSource requestedSource) async {
    try {
      final options = await Future.wait([
        repository.categories(),
        repository.countries(),
      ]);
      if (source != requestedSource || _disposed) return;
      categories = options[0];
      countries = options[1];
      notifyListeners();
    } catch (_) {}
  }

  Future<void> applyFilters({
    required String type,
    required String title,
    String? newLanguage,
    String? newCategory,
    String? newCountry,
    int? newYear,
    String newSortField = 'modified.time',
    String newSortType = 'desc',
  }) async {
    currentPage = 1;
    language = newLanguage;
    category = newCategory;
    country = newCountry;
    year = newYear;
    hasActiveFilters =
        newLanguage != null ||
        newCategory != null ||
        newCountry != null ||
        newYear != null ||
        newSortField != 'modified.time' ||
        newSortType != 'desc';
    sortField = newSortField;
    sortType = newSortType;
    activeTitle = title;
    activeSlug = type;
    await _load(() => _categoryPage(type, 1));
  }

  Future<void> search(String keyword, {int page = 1}) {
    searchKeyword = keyword;
    activeTitle = 'Kết quả tìm kiếm: $keyword';
    activeSlug = 'search';
    currentPage = page;
    return _load(
      () => repository.search(keyword, page: page),
      failureMessage: 'Không thể tìm kiếm phim. Vui lòng thử lại.',
    );
  }

  Future<void> loadCategory(String title, String slug) async {
    activeTitle = title;
    activeSlug = slug;
    currentPage = 1;
    hasActiveFilters = false;
    await _load(() => repository.category(slug));
  }

  Future<void> goToPage(int page) async {
    final slug = activeSlug;
    if (slug == null || page < 1 || page > totalPages) return;
    if (slug == 'search') {
      await search(searchKeyword, page: page);
    } else {
      currentPage = page;
      await _load(() => _categoryPage(slug, page));
    }
  }

  Future<MoviePage> _categoryPage(String slug, int page) {
    if (!hasActiveFilters) return repository.category(slug, page: page);
    return repository.filtered(
      type: slug,
      language: language,
      category: category,
      country: country,
      year: year,
      sortField: sortField,
      sortType: sortType,
      page: page,
    );
  }

  Future<void> _load(
    Future<MoviePage> Function() request, {
    String failureMessage = 'Không thể tải danh sách phim. Vui lòng thử lại.',
  }) async {
    final requestId = ++_requestId;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final result = await request();
      if (requestId != _requestId) return;
      movies = result.movies;
      totalPages = result.totalPages;
    } catch (_) {
      if (requestId == _requestId) error = failureMessage;
    } finally {
      if (requestId == _requestId) {
        loading = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _requestId++;
    super.dispose();
  }
}
