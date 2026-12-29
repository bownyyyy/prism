import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/prism_object.dart';
import 'package:prism_client/domain/view_definition.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

const collectionColors = {'dusk': '傍晚', 'gold': '午后', 'night': '夜晚', 'dawn': '清晨', 'noon': '正午'};

Color collectionColor(PrismTokens t, String? key, [int index = 0]) => switch (key) {
  'dusk' => t.dlDusk,
  'gold' => t.dlGold,
  'night' => t.dlNight,
  'dawn' => t.dlDawn,
  'noon' => t.dlNoon,
  _ => [t.dlDusk, t.dlGold, t.dlNight, t.dlDawn, t.dlNoon][index % 5],
};

// Compute writes a read receipt. Never restart a table query or a compute
// request on its own receipt. Source and policy edits are still immediate.
final collectionTypes = {...projectionTypes}..removeAll({'activity', 'outbox'});
final catalogProvider =
    StateNotifierProvider.autoDispose<
      ProjectionReader<CollectionCatalog>,
      AsyncValue<CollectionCatalog>
    >(
      (ref) =>
          ProjectionReader(ref.watch(libraryProvider), () => const LoadCatalog(), collectionTypes),
    );

final collectionProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<CollectionData?>, AsyncValue<CollectionData?>, ViewKey>(
      (ref, key) =>
          ProjectionReader(ref.watch(libraryProvider), () => LoadCollection(key), collectionTypes),
    );

final extensionsProvider =
    StateNotifierProvider.autoDispose<
      ProjectionReader<List<CatalogItem>>,
      AsyncValue<List<CatalogItem>>
    >(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const ListExtensions(), {
        ...collectionTypes,
        'outbox',
      }),
    );

final calculationsProvider =
    StateNotifierProvider.autoDispose<
      ProjectionReader<List<CalculationTemplate>>,
      AsyncValue<List<CalculationTemplate>>
    >(
      (ref) => ProjectionReader(
        ref.watch(libraryProvider),
        () => const ListComputations(),
        collectionTypes,
      ),
    );

final coverProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({String id, int v, String? field})>(
      (ref, key) => ref
          .watch(libraryProvider)
          .request(CollectionCover(SourceRef(key.id, v: key.v), field: key.field)),
    );

final choiceProvider = StateNotifierProvider.autoDispose
    .family<
      ProjectionReader<List<ObjectChoice>>,
      AsyncValue<List<ObjectChoice>>,
      ({String? type, String? exclude, String query, int limit})
    >(
      (ref, q) => ProjectionReader(
        ref.watch(libraryProvider),
        () => CollectionChoices(q.query, type: q.type, exclude: q.exclude, limit: q.limit),
        collectionTypes,
      ),
    );

final commandProvider = Provider<CommandDispatcher>(
  (ref) => CommandDispatcher(ref.watch(libraryProvider)),
);

/// All dynamic view writes share the same binding and revision checks in the
/// worker. Read-only fallback views do not get a writable command.
class CommandDispatcher {
  const CommandDispatcher(this.library);
  final Library library;
  Future<SourceRef> save(CollectionData data, ViewRow? row, Json values, {String? title}) {
    if (!data.editable || row?.readOnly == true) throw StateError('只读视图');
    return library.request(WriteEntry(data.version, values, entry: row?.ref, title: title));
  }

  Future<void> include(CollectionData data, SourceRef note) =>
      library.request(AddCollectionMember(data.version.book, note));
  Future<String> create(CreateCollection command) => library.request(command);
  Future<String> addView(CreateView command) => library.request(command);
  Future<void> fields(CollectionData data, List<FieldSpec> fields) =>
      library.request(UpdateFields(data.version.book, data.version.schema, fields));
  Future<SourceRef> change(ChangeExtension command) => library.request(command);
}
