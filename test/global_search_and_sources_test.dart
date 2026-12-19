import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/utils/title_matcher.dart';
import 'package:komiflow/core/widgets/app_snackbar.dart';
import 'package:komiflow/features/browse/global_search_filters.dart';
import 'package:komiflow/features/detail/manga_sources_logic.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:material_ui/material_ui.dart';

Manga _manga(
  String title, {
  String original = '',
  List<String> genres = const [],
  MangaStatus status = MangaStatus.unknown,
}) =>
    Manga(
      id: 's::$title',
      sourceId: 's',
      url: '/$title',
      title: title,
      originalTitle: original,
      genres: genres,
      status: status,
    );

Chapter _ch(String name, double number, {int uploaded = 0}) => Chapter(
      id: name,
      mangaId: 'm',
      url: '/$name',
      name: name,
      chapterNumber: number,
      uploadedAt: uploaded,
    );

List<SourceFilter> _mihonLikeFilters() => [
      HeaderSourceFilter(id: 'h', name: 'Catatan'),
      SelectSourceFilter(
        id: 'status',
        name: 'Status',
        values: const ['All', 'Ongoing', 'Completed'],
      ),
      GroupSourceFilter(
        id: 'genres',
        name: 'Genres',
        filters: [
          TriStateSourceFilter(id: 'g1', name: 'Action'),
          TriStateSourceFilter(id: 'g2', name: 'Sci-Fi'),
          TriStateSourceFilter(id: 'g3', name: 'Romance'),
        ],
      ),
    ];

void main() {
  group('Snackbar helper', () {
    test('snackbar with an action still times out', () {
      final bar = buildAppSnackBar('x', actionLabel: 'Lihat', onAction: () {});
      expect(bar.persist, isFalse);
      expect(bar.action, isNotNull);
      expect(bar.showCloseIcon, isTrue);
    });

    testWidgets('a new message replaces the visible one instead of queueing',
        (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) {
                ctx = c;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      showAppSnackBar(ctx, 'pertama');
      await tester.pumpAndSettle();
      showAppSnackBar(ctx, 'kedua');
      await tester.pumpAndSettle();
      expect(find.text('pertama'), findsNothing);
      expect(find.text('kedua'), findsOneWidget);

      // Auto-dismisses after its duration.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('kedua'), findsNothing);
    });
  });

  group('Global search filters', () {
    test('normalizeGenre ignores case, spaces and dashes', () {
      expect(normalizeGenre('Sci-Fi'), normalizeGenre('sci fi'));
      expect(normalizeGenre('Slice of Life'), 'sliceoflife');
    });

    test('toggleGenre cycles include -> exclude -> off', () {
      var o = const GlobalSearchOptions();
      o = o.toggleGenre('Action');
      expect(o.genres['Action'], FilterTriState.include);
      o = o.toggleGenre('action');
      expect(o.genres['Action'], FilterTriState.exclude);
      o = o.toggleGenre('Action');
      expect(o.genres, isEmpty);
    });

    test('applyGlobalOptions maps genres and status onto a clone', () {
      final original = _mihonLikeFilters();
      final options = const GlobalSearchOptions(
        genres: {
          'sci fi': FilterTriState.include,
          'Romance': FilterTriState.exclude,
          'Isekai': FilterTriState.include,
        },
        status: GlobalStatusFilter.completed,
      );
      final applied = applyGlobalOptions(original, options);

      expect(applied.statusApplied, isTrue);
      expect(applied.matchedGenres, {'scifi', 'romance'});
      final group = applied.filters[2] as GroupSourceFilter;
      final states = {
        for (final f in group.filters.cast<TriStateSourceFilter>())
          f.name: f.state,
      };
      expect(states['Sci-Fi'], FilterTriState.include);
      expect(states['Romance'], FilterTriState.exclude);
      expect(states['Action'], FilterTriState.ignore);
      expect((applied.filters[1] as SelectSourceFilter).selectedIndex, 2);

      // The source's own list stays untouched.
      expect(original.hasActiveFilters, isFalse);
    });

    test('checkbox genres only include, and only inside a genre group', () {
      final filters = <SourceFilter>[
        CheckBoxSourceFilter(id: 'x', name: 'Action'),
        GroupSourceFilter(
          id: 'tags',
          name: 'Tags',
          filters: [CheckBoxSourceFilter(id: 'a', name: 'Action')],
        ),
      ];
      final applied = applyGlobalOptions(
        filters,
        const GlobalSearchOptions(genres: {'Action': FilterTriState.include}),
      );
      expect((applied.filters[0] as CheckBoxSourceFilter).state, isFalse);
      final inner = (applied.filters[1] as GroupSourceFilter).filters.first
          as CheckBoxSourceFilter;
      expect(inner.state, isTrue);
    });

    test('collectGenreNames reads groups and genre dropdowns', () {
      final names = collectGenreNames([
        ..._mihonLikeFilters(),
        SelectSourceFilter(
          id: 'genre',
          name: 'Genre',
          values: const ['All', 'Isekai', 'Mecha'],
        ),
      ]);
      expect(names, containsAll(['Action', 'Sci-Fi', 'Isekai', 'Mecha']));
      expect(names, isNot(contains('All')));
      expect(names, isNot(contains('Ongoing')));
    });

    test('client-side match keeps unknown data and drops conflicts', () {
      const options = GlobalSearchOptions(
        genres: {'Action': FilterTriState.include, 'Horror': FilterTriState.exclude},
        status: GlobalStatusFilter.ongoing,
      );
      expect(mangaMatchesOptions(_manga('a'), options), isTrue);
      expect(
        mangaMatchesOptions(_manga('b', genres: ['Action']), options),
        isTrue,
      );
      expect(
        mangaMatchesOptions(_manga('c', genres: ['Action', 'Horror']), options),
        isFalse,
      );
      expect(
        mangaMatchesOptions(
          _manga('d', genres: ['Action'], status: MangaStatus.completed),
          options,
        ),
        isFalse,
      );
      // Genres the source already filtered are not checked again.
      expect(
        mangaMatchesOptions(
          _manga('e', genres: ['Comedy']),
          options,
          skipGenres: {'action'},
        ),
        isTrue,
      );
    });
  });

  group('Title matching for Sumber Lain', () {
    test('normalize drops bracketed notes and punctuation', () {
      expect(TitleMatcher.normalize('Alice 19th (Official)'), 'alice 19th');
      expect(TitleMatcher.normalize('Alice 19th [END]'), 'alice 19th');
    });

    test('score ranks exact > contained > unrelated', () {
      expect(TitleMatcher.score('Alice 19th', 'alice 19TH'), 1);
      expect(TitleMatcher.score('Alice 19th', 'Alice 19th (Official)'), 1);
      expect(
        TitleMatcher.score('Alice 19th', 'Alice 19th: The Lotis Master'),
        greaterThan(TitleMatcher.minScore),
      );
      expect(
        TitleMatcher.score('Alice 19th', 'Alice in Wonderland'),
        lessThan(TitleMatcher.minScore),
      );
      expect(TitleMatcher.score('One Piece', 'Onepiece'), greaterThan(0.9));
    });

    test('pickBestMatch prefers the closest title, also via original title', () {
      final results = [
        _manga('Alice in Borderland'),
        _manga('Alice 19th: The Lotis Master'),
        _manga('Alice 19th'),
      ];
      final best = pickBestMatch(results, ['Alice 19th']);
      expect(best?.manga.title, 'Alice 19th');

      final viaOriginal = pickBestMatch(
        [_manga('Arisu Jukyuu', original: 'Alice 19th')],
        ['Alice 19th'],
      );
      expect(viaOriginal, isNotNull);

      expect(pickBestMatch([_manga('Naruto')], ['Alice 19th']), isNull);
    });

    test('summarizeChapters finds count and newest chapter', () {
      final s = summarizeChapters([
        _ch('Ch. 39', 39, uploaded: 100),
        _ch('Ch. 40', 40, uploaded: 50),
        _ch('Ch. 40.1', 40.1, uploaded: 200),
      ]);
      expect(s.count, 3);
      expect(s.latestName, 'Ch. 40.1');
      expect(s.latestUploadedAt, 200);
      expect(summarizeChapters(const []).count, 0);
    });

    test('searchTitlesFor removes empty and duplicate titles', () {
      final titles = searchTitlesFor(
        _manga('Alice 19th', original: 'alice 19th'),
        extra: ['', 'アリス19th'],
      );
      expect(titles, ['Alice 19th', 'アリス19th']);
    });
  });
}
