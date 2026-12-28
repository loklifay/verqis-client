import 'package:meta/meta.dart';

import '../../core/ids.dart';
import '../icons/chosen_icon.dart';

/// Chosen applications switched on and off as one. Membership lives in
/// [TrafficPolicy.appGroupOf], whose shape keeps an app in one group at most.
@immutable
final class AppGroup {
  const AppGroup({
    required this.id,
    required this.name,
    this.enabled = true,
    this.icon,
  });

  AppGroup.named(this.name) : id = newLocalId(), enabled = true, icon = null;

  final String id;
  final String name;
  final bool enabled;

  /// Null shows the mark every category without one shares.
  final ChosenIcon? icon;

  AppGroup copyWith({String? name, bool? enabled, ChosenIcon? icon}) =>
      AppGroup(
        id: id,
        name: name ?? this.name,
        enabled: enabled ?? this.enabled,
        icon: icon ?? this.icon,
      );

  @override
  bool operator ==(Object other) => other is AppGroup && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
