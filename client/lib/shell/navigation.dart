import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:prism_client/shell/ui.dart';
import 'package:prism_client/state/session.dart';

typedef Destination = ({String path, String label, String short, PrismIcons? icon});
const destinations = <Destination>[
  (path: '/today', label: '今日', short: '今日', icon: PrismIcons.today),
  (path: '/notes', label: '笔记库', short: '笔记', icon: PrismIcons.notes),
  (path: '/graph', label: '知识图谱', short: '图谱', icon: PrismIcons.graph),
  (path: '/assistant', label: 'AI 助手', short: '助手', icon: null),
];
const settingsDestination = (
  path: '/settings',
  label: '设置',
  short: '设置',
  icon: PrismIcons.settings,
);

String notePath(String id) => '/notes/${Uri.encodeComponent(id)}';
String chatPath(String id, {String? message}) => Uri(
  path: '/assistant',
  queryParameters: {'tab': 'chat', 'chat': id, 'message': ?message},
).toString();
String graphPath(String id) => Uri(path: '/graph', queryParameters: {'id': id}).toString();
String taskPath(String id, {bool reply = false, bool today = false}) => Uri(
  path: '/assistant',
  queryParameters: {'work': id, if (reply) 'reply': '1', if (today) 'from': 'today'},
).toString();
String collectionPath(String id, {String? view}) => Uri(
  pathSegments: ['', 'collections', id],
  queryParameters: view == null ? null : {'view': view},
).toString();
String topicPath(String id) => '/topics/${Uri.encodeComponent(id)}';
String extensionPath([String? id]) =>
    Uri(path: '/extensions', queryParameters: id == null ? null : {'id': id}).toString();
const settingsTabs = ['', 'devices', 'conflicts', 'voice', 'triage', 'update'];
String settingsPath(int index) =>
    index > 0 && index < settingsTabs.length ? '/settings?tab=${settingsTabs[index]}' : '/settings';

extension ShellRoutes on Uri {
  bool get showMobileDock => switch (path) {
    '/today' => !schedule,
    '/notes' || '/graph' => true,
    '/assistant' => !queryParameters.containsKey('work'),
    _ => false,
  };

  int get tabIndex =>
      destinations.indexWhere((d) => selected(d.path) || d.path == '/notes' && collectionArea);

  bool get detail => path.startsWith('/notes/') || collectionArea || path == '/settings';

  bool isChildOf(Uri parent) =>
      path == '/settings' && parent.path != path ||
      parent.path == '/notes' && (path.startsWith('/notes/') || path == '/collections') ||
      parent.path == '/collections' && collectionArea && path != parent.path ||
      path == '/extensions' &&
          parent.path == path &&
          queryParameters.containsKey('id') &&
          !parent.queryParameters.containsKey('id');

  List<String> get graphTrail =>
      queryParameters['trail']?.split(',').where((s) => s.isNotEmpty).toList() ?? const [];
  String get previousGraph {
    final stack = graphTrail;
    if (stack.isEmpty) return '/graph';
    return Uri(
      path: '/graph',
      queryParameters: {
        'id': stack.last,
        if (stack.length > 1) 'trail': stack.take(stack.length - 1).join(','),
      },
    ).toString();
  }

  bool get collectionArea =>
      path.startsWith('/collections') ||
      path.startsWith('/topics/') ||
      path.startsWith('/views/') ||
      path == '/extensions';
  bool get asking => path.startsWith('/notes') && queryParameters['ask'] == '1';
  bool get focused => path == '/today' && queryParameters['focus'] == '1';
  bool get schedule => path == '/today' && queryParameters['schedule'] == '1';
  bool selected(String destination) =>
      path == destination ||
      destination == '/notes' && (path.startsWith('/topics/') || path == '/collections') ||
      path.startsWith('$destination/') ||
      path == '/capture' && destination == '/today';
}

final overlayRailProvider = StateProvider<bool>((ref) => false);
final returnPathProvider = StateProvider<String>((ref) => '/today');

/// Leave an editor without unfocusing the shell's own scope. Unfocusing a
/// scope itself hands keyboard dispatch back to the root Navigator.
void dismissEditor() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus is! FocusScopeNode) focus?.unfocus();
}

void navigate(BuildContext context, WidgetRef ref, String path) {
  final current = GoRouterState.of(context).uri;
  final target = Uri.parse(path);
  if (target.path == '/settings' && current.path != '/settings') {
    ref.read(returnPathProvider.notifier).state = current.toString();
  }
  ref.read(overlayRailProvider.notifier).state = false;
  dismissEditor();
  if (context.handset && target.isChildOf(current)) {
    // A live parent lets the system back gesture and the in-app swipe
    // reveal the same scroll position, without rebuilding a second list.
    unawaited(context.push<void>(path));
  } else {
    context.go(path);
  }
}

void toggleRail(BuildContext context, WidgetRef ref) {
  if (context.wide) {
    final pref = ref.read(preferencesProvider);
    unawaited(
      attempt(
        context,
        () => ref.read(preferencesProvider.notifier).change(collapsed: !pref.collapsed),
      ),
    );
  } else {
    ref.read(overlayRailProvider.notifier).update((v) => !v);
  }
}
