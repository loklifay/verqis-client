import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/settings/privacy.dart';
import '../icons/app_icons.dart';
import '../widgets/message_kind.dart';

part 'toast_queue.g.dart';

const Duration _defaultToastDuration = Duration(seconds: 5);

/// Long enough to reach for the way back.
const Duration _undoableToastDuration = Duration(seconds: 8);

@immutable
final class ToastMessage {
  const ToastMessage({
    required this.id,
    required this.kind,
    required this.title,
    this.description,
    this.descriptionPrivacy,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.duration = _defaultToastDuration,
    this.repeats = 1,
    this.countRepeats = true,
    this.busy = false,
  });

  final int id;
  final AppMessageKind kind;
  final String title;
  final String? description;

  /// Covers [description] under the streamer mode as the screens cover the
  /// same value: a toast naming what was removed names an address or a rule.
  final PrivacyCategory? descriptionPrivacy;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Drawn instead of [actionLabel], which then only names it aloud.
  final IconData? actionIcon;

  final Duration duration;

  /// Identical messages fold into one with a count.
  final int repeats;

  /// False for a notice that stays true across edits: its life restarts.
  final bool countRepeats;

  /// A spinner and no clock. The caller ends it by id.
  final bool busy;

  bool saysTheSameAs(ToastMessage other) =>
      other.kind == kind &&
      other.title == title &&
      other.description == description;

  ToastMessage get repeated => ToastMessage(
    id: id,
    kind: kind,
    title: title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    actionIcon: actionIcon,
    duration: duration,
    repeats: repeats + 1,
    countRepeats: countRepeats,
    busy: busy,
  );
}

@immutable
final class ToastQueueState {
  const ToastQueueState({
    this.visible = const <ToastMessage>[],
    this.pending = const <ToastMessage>[],
  });

  final List<ToastMessage> visible;
  final List<ToastMessage> pending;
}

@Riverpod(keepAlive: true)
class ToastQueue extends _$ToastQueue {
  static const int maxVisible = 3;

  int _nextId = 0;

  @override
  ToastQueueState build() => const ToastQueueState();

  void info(
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = _defaultToastDuration,
  }) => show(
    AppMessageKind.info,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );

  void tip(
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = _defaultToastDuration,
  }) => show(
    AppMessageKind.tip,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );

  void important(
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = _defaultToastDuration,
  }) => show(
    AppMessageKind.important,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );

  void success(
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = _defaultToastDuration,
  }) => show(
    AppMessageKind.success,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );

  void warning(
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = _defaultToastDuration,
  }) => show(
    AppMessageKind.warning,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );

  void error(
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = _defaultToastDuration,
  }) => show(
    AppMessageKind.error,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: actionLabel,
    onAction: onAction,
    duration: duration,
  );

  /// What was done at once, and the way back while the toast stands.
  /// [description] names what it was done to.
  int undoable(
    String title, {
    required String undoLabel,
    required VoidCallback onUndo,
    AppMessageKind kind = AppMessageKind.info,
    String? description,
    PrivacyCategory? descriptionPrivacy,
  }) => show(
    kind,
    title,
    description: description,
    descriptionPrivacy: descriptionPrivacy,
    actionLabel: undoLabel,
    onAction: onUndo,
    actionIcon: AppIcons.undo,
    duration: _undoableToastDuration,
  );

  /// Answers with the id that ends it.
  int working(String title) =>
      show(AppMessageKind.info, title, busy: true, countRepeats: false);

  /// A repeat folds into the message already there and returns its id.
  int show(
    AppMessageKind kind,
    String title, {
    String? description,
    PrivacyCategory? descriptionPrivacy,
    String? actionLabel,
    VoidCallback? onAction,
    IconData? actionIcon,
    Duration duration = _defaultToastDuration,
    bool countRepeats = true,
    bool busy = false,
  }) {
    final message = ToastMessage(
      id: _nextId++,
      kind: kind,
      title: title,
      description: description,
      descriptionPrivacy: descriptionPrivacy,
      actionLabel: actionLabel,
      onAction: onAction,
      actionIcon: actionIcon,
      duration: duration,
      countRepeats: countRepeats,
      busy: busy,
    );

    final shown = state.visible.indexWhere(message.saysTheSameAs);
    if (shown >= 0) {
      state = ToastQueueState(
        visible: [
          for (var index = 0; index < state.visible.length; index++)
            if (index == shown)
              state.visible[index].repeated
            else
              state.visible[index],
        ],
        pending: state.pending,
      );
      return state.visible[shown].id;
    }

    state = state.visible.length < maxVisible
        ? ToastQueueState(
            visible: [...state.visible, message],
            pending: state.pending,
          )
        : ToastQueueState(
            visible: state.visible,
            pending: [...state.pending, message],
          );
    return message.id;
  }

  void dismiss(int id) {
    final visible = state.visible
        .where((message) => message.id != id)
        .toList(growable: false);
    if (visible.length == state.visible.length) {
      state = ToastQueueState(
        visible: state.visible,
        pending: state.pending
            .where((message) => message.id != id)
            .toList(growable: false),
      );
      return;
    }
    if (state.pending.isEmpty) {
      state = ToastQueueState(visible: visible, pending: state.pending);
      return;
    }
    state = ToastQueueState(
      visible: [...visible, state.pending.first],
      pending: state.pending.sublist(1),
    );
  }

  void dismissAll() => state = const ToastQueueState();
}
