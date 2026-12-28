/// An SSH host as typed: `[2001:db8::1]` loses its brackets, and in
/// `[2001:db8::1]:2222` the port after them wins over the port field. Anything
/// else stays as typed, a bare IPv6 literal included.
({String host, int? port}) parseSshAddress(String typed) {
  final text = typed.trim();
  if (!text.startsWith('[')) return (host: text, port: null);
  final closing = text.indexOf(']');
  if (closing < 2) return (host: text, port: null);

  final host = text.substring(1, closing);
  final rest = text.substring(closing + 1);
  if (rest.isEmpty) return (host: host, port: null);
  if (!rest.startsWith(':')) return (host: text, port: null);
  final port = int.tryParse(rest.substring(1));
  if (port == null || port < 1 || port > 65535) {
    return (host: text, port: null);
  }
  return (host: host, port: port);
}
