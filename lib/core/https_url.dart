/// `https` only: over plain HTTP anything on the way could rewrite the answer
/// or read a token in the address.
Uri? httpsUrl(String value) {
  final url = Uri.tryParse(value.trim());
  if (url == null || url.scheme != 'https' || url.host.isEmpty) return null;
  return url;
}
