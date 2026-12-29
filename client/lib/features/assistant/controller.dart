import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_client/data/worker/data_worker.dart';
import 'package:prism_client/domain/models/activity.dart';
import 'package:prism_client/state/session.dart';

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
    .family<ProjectionReader<Governance>, AsyncValue<Governance>, ({bool retired, int limit})>(
      (ref, k) => ProjectionReader(
        ref.watch(libraryProvider),
        () => LoadGovernance(retired: k.retired, limit: k.limit),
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
