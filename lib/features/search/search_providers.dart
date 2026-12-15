import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import 'search_repository.dart';

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';
  void set(String value) => state = value;
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(SearchQueryNotifier.new);

final searchResultsProvider = StreamProvider.autoDispose<List<SearchHit>>((ref) {
  final query = ref.watch(searchQueryProvider);
  return ref.watch(searchRepositoryProvider).watch(query);
});

/// Focus node of the sidebar search field, so ⌘F can focus it from anywhere.
final searchFocusProvider = Provider((ref) {
  final node = FocusNode(debugLabel: 'search');
  ref.onDispose(node.dispose);
  return node;
});
