/// [host] as it goes before `:port` or into a URL: an IPv6 literal in brackets.
String bracketedHost(String host) => host.contains(':') ? '[$host]' : host;
