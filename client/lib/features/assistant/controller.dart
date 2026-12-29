import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/db/local_store.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/domain/models/knowledge.dart';
import 'package:prism_client/state/session.dart';

typedef ChatFilter = ({String query, bool archived, int limit});
final conversationsProvider = StateNotifierProvider.autoDispose
    .family<
      ProjectionReader<List<ConversationSummary>>,
      AsyncValue<List<ConversationSummary>>,
      ChatFilter
    >(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadConversations(
          query: k.query,
          includeArchived: k.archived,
          archivedOnly: k.archived,
          limit: k.limit,
        ),
        projectionTypes,
      ),
    );

/// Keep the implicit selection stable across pins, inbound messages and
/// other sidebar reordering. Global voice capture reads this same selection.
final activeChatProvider = StateProvider.autoDispose<String?>((ref) {
  final chats = conversationsProvider((query: '', archived: false, limit: 60));
  ref.listen(chats, (_, next) {
    final rows = next.valueOrNull;
    if (rows != null && !rows.any((row) => row.id == ref.controller.state)) {
      ref.controller.state = rows.firstOrNull?.id;
    }
  });
  return ref.read(chats).valueOrNull?.firstOrNull?.id;
});

typedef ChatPage = ({String id, int offset, String? anchor});
final conversationProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<ConversationDetail>, AsyncValue<ConversationDetail>, ChatPage>(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadConversationDetail(k.id, offset: k.offset, anchor: k.anchor),
        projectionTypes,
        id: k.id,
      ),
    );

final adoptedNoteProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<String?>, AsyncValue<String?>, String>(
      (ref, id) => ProjectionReader(
        ref.watch(libraryProvider),
        () => GetAdoptedNote(id),
        projectionTypes,
        id: id,
      ),
    );

final lastModelProvider =
    StateNotifierProvider.autoDispose<ProjectionReader<Activity?>, AsyncValue<Activity?>>(
      (ref) => ProjectionReader(ref.watch(libraryProvider), () => const LastModel(), {
        'activity',
        'sync',
      }),
    );

final queueProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<TaskQueue>, AsyncValue<TaskQueue>, ({String query, int limit})>((
      ref,
      k,
    ) {
      final clock = ref.watch(clockProvider);
      return ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadQueue(clock.now, query: k.query, limit: k.limit),
        projectionTypes,
        interval: const Duration(minutes: 1),
      );
    });

final taskProvider = StateNotifierProvider.autoDispose
    .family<ProjectionReader<TaskDetails?>, AsyncValue<TaskDetails?>, String>(
      (ref, id) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadTask(id),
        projectionTypes,
        id: id,
        interval: const Duration(minutes: 1),
      ),
    );

final governanceProvider = StateNotifierProvider.autoDispose
    .family<
      ProjectionReader<Governance>,
      AsyncValue<Governance>,
      ({bool retired, int limit, MemoryTier? tier})
    >(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadGovernance(retired: k.retired, limit: k.limit, tier: k.tier),
        projectionTypes,
      ),
    );

final ledgerProvider = StateNotifierProvider.autoDispose
    .family<
      ProjectionReader<LedgerPage>,
      AsyncValue<LedgerPage>,
      ({LedgerFilter filter, String? workId, int limit})
    >(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadLedger(filter: k.filter, workId: k.workId, limit: k.limit),
        projectionTypes,
      ),
    );

// Quick questions should never consume the user's in-progress composer draft.
Future<void> sendQuestion(WidgetRef ref, String conversationId, String text) async {
  await ref
      .read(libraryProvider)
      .save(
        Edit('message', {
          'conversationId': conversationId,
          'role': 'user',
          'mode': 'queue',
          'text': text.trim(),
        }),
      );
}
