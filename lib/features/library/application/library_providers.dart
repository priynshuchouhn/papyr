import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/models/library_models.dart';

enum LibraryLayout { grid, list }

@immutable
class LibraryViewOptions {
  const LibraryViewOptions({
    this.layout = LibraryLayout.grid,
    this.sort = DocumentSort.modified,
    this.filter = KindFilter.any,
  });

  final LibraryLayout layout;
  final DocumentSort sort;
  final KindFilter filter;

  LibraryViewOptions copyWith({LibraryLayout? layout, DocumentSort? sort, KindFilter? filter}) =>
      LibraryViewOptions(layout: layout ?? this.layout, sort: sort ?? this.sort, filter: filter ?? this.filter);
}

class LibraryViewNotifier extends Notifier<LibraryViewOptions> {
  @override
  LibraryViewOptions build() => const LibraryViewOptions();

  void setLayout(LibraryLayout layout) => state = state.copyWith(layout: layout);
  void setSort(DocumentSort sort) => state = state.copyWith(sort: sort);
  void setFilter(KindFilter filter) => state = state.copyWith(filter: filter);
}

final libraryViewProvider = NotifierProvider<LibraryViewNotifier, LibraryViewOptions>(LibraryViewNotifier.new);

@immutable
class DocumentQuery {
  const DocumentQuery(this.scope, this.sort, this.filter);
  final LibraryScope scope;
  final DocumentSort sort;
  final KindFilter filter;

  @override
  bool operator ==(Object other) =>
      other is DocumentQuery && other.scope == scope && other.sort == sort && other.filter == filter;

  @override
  int get hashCode => Object.hash(scope, sort, filter);
}

final documentsProvider = StreamProvider.autoDispose.family<List<LibraryDocument>, DocumentQuery>(
  (ref, q) => ref.watch(libraryRepositoryProvider).watchDocuments(q.scope, sort: q.sort, filter: q.filter),
);

final foldersProvider = StreamProvider<List<Folder>>((ref) => ref.watch(libraryRepositoryProvider).watchFolders());

final folderCountsProvider = StreamProvider<Map<String?, int>>(
  (ref) => ref.watch(libraryRepositoryProvider).watchFolderCounts(),
);

final trashCountProvider = StreamProvider<int>((ref) => ref.watch(libraryRepositoryProvider).watchTrashCount());

final documentProvider = StreamProvider.autoDispose.family<LibraryDocument?, String>(
  (ref, id) => ref.watch(libraryRepositoryProvider).watchDocument(id),
);

/// Folder ids currently expanded in the sidebar tree.
class ExpandedFoldersNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void toggle(String id) => state = state.contains(id) ? ({...state}..remove(id)) : {...state, id};
  void expand(String id) => state = {...state, id};
}

final expandedFoldersProvider = NotifierProvider<ExpandedFoldersNotifier, Set<String>>(ExpandedFoldersNotifier.new);
