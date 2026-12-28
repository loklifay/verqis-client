import 'package:meta/meta.dart';

/// A program listening on a local TCP port this app wanted. [name] is empty
/// when the process would not open.
@immutable
final class PortHolder {
  const PortHolder({required this.pid, required this.name});

  final int pid;
  final String name;

  @override
  bool operator ==(Object other) =>
      other is PortHolder && other.pid == pid && other.name == name;

  @override
  int get hashCode => Object.hash(pid, name);
}
