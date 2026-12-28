enum ChainFamily { wireGuard, xray }

/// Whether another family stands between two XRay servers of [chain], the
/// server of the session last.
bool chainSplitsXray(List<ChainFamily?> chain) => chain
    .skipWhile((family) => family != ChainFamily.xray)
    .skipWhile((family) => family == ChainFamily.xray)
    .contains(ChainFamily.xray);

/// Whether addresses can leave from the server at [hop] of [hops], the ones
/// before the [exit]. The WireGuard family gives packets, and XRay takes none.
bool chainLetsOut(
  int hop,
  List<ChainFamily?> hops, {
  required ChainFamily? exit,
}) => exit == ChainFamily.xray || hop > hops.lastIndexOf(ChainFamily.xray);
