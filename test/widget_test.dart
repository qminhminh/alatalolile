import 'dart:async';
import 'dart:convert';

import 'package:alatalolile/data/movie_repository.dart';
import 'package:alatalolile/pages/home_page.dart';
import 'package:alatalolile/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

http.Response movieResponse(String name, {bool nested = true}) {
  final items = [
    {'slug': 'test-movie', 'name': name},
  ];
  final pagination = {'totalPages': 3};
  return http.Response(
    jsonEncode(
      nested
          ? {
              'data': {
                'items': items,
                'params': {'pagination': pagination},
              },
            }
          : {'items': items, 'pagination': pagination},
    ),
    200,
    headers: {'content-type': 'application/json'},
  );
}

void main() {
  testWidgets(
    'pages through new films and submits search after a suggestion error',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final requests = <Uri>[];
      var searchRequests = 0;
      final state = AppState(
        MovieRepository(
          client: MockClient((request) async {
            final uri = request.url;
            requests.add(uri);
            final page = uri.queryParameters['page'];
            switch (uri.path) {
              case '/danh-sach/phim-moi-cap-nhat-v3':
                return movieResponse('Phim mới trang $page', nested: false);
              case '/v1/api/tim-kiem':
                searchRequests++;
                if (searchRequests == 1) return http.Response('', 429);
                expect(uri.queryParameters['keyword'], 'Mắt biếc');
                return movieResponse('Mắt biếc trang $page');
              default:
                return http.Response('', 404);
            }
          }),
        ),
      );
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: const MaterialApp(home: HomePage()),
        ),
      );

      await tester.tap(find.text('Phim mới'));
      await tester.pumpAndSettle();
      expect(find.text('Phim mới trang 1'), findsOneWidget);
      await tester.tap(find.text('2'));
      await tester.pumpAndSettle();
      expect(find.text('Phim mới trang 2'), findsOneWidget);
      expect(requests.last.queryParameters['page'], '2');

      await tester.enterText(find.byType(TextField), 'Mắt biếc');
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.takeException(), isNull);
      expect(find.text('Phim mới trang 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Tìm kiếm'));
      await tester.pumpAndSettle();
      expect(find.text('Mắt biếc trang 1'), findsOneWidget);
      await tester.tap(find.text('2'));
      await tester.pumpAndSettle();
      expect(find.text('Mắt biếc trang 2'), findsOneWidget);
    },
  );

  test('ignores an older search result after opening a category', () async {
    final pendingSearch = Completer<http.Response>();
    final state = AppState(
      MovieRepository(
        client: MockClient((request) {
          if (request.url.path == '/v1/api/tim-kiem') {
            return pendingSearch.future;
          }
          return Future.value(movieResponse('Phim lẻ'));
        }),
      ),
    );
    addTearDown(state.dispose);

    final search = state.search('Mắt biếc');
    await state.loadCategory('Phim lẻ', 'phim-le');
    pendingSearch.complete(movieResponse('Kết quả cũ'));
    await search;

    expect(state.activeSlug, 'phim-le');
    expect(state.movies.single.name, 'Phim lẻ');
    expect(state.totalPages, 3);
    expect(state.loading, isFalse);
  });
}
