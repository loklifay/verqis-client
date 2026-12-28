import 'connection_state.dart';

/// What passive keepalives alone could account for over a window:
/// `amneziawg-go` counts them as received, one per ten-second keepalive.
int keepaliveBudget(Duration window) => 64 * window.inMilliseconds ~/ 10000;

/// A completed handshake, or bytes back where there is none. A chain's entry
/// answers with keepalives whatever the exit does, so only more counts.
bool farEndAnswered(
  TunnelStatistics sample, {
  required bool chained,
  required Duration window,
}) => chained
    ? sample.ownReceivedBytes > keepaliveBudget(window)
    : sample.lastHandshake != null || sample.ownReceivedBytes > 0;

/// Whether a session connected for [connectedFor] asked the far end for
/// something and has heard nothing back within [window]. Beside a selector that
/// answers the counters do not say what was asked, so it is never said.
bool neverAnswered(
  TunnelStatistics sample, {
  required Duration connectedFor,
  required Duration window,
}) =>
    connectedFor >= window &&
    sample.ownSentBytes > 0 &&
    sample.selectorReceivedBytes == 0 &&
    !farEndAnswered(sample, chained: false, window: window);
