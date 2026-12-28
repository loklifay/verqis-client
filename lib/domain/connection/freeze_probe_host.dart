/// Where the freeze check of an XRay way in sends its padded request: a host
/// any exit reaches, asked through the entrance.
enum FreezeProbeHost {
  gstatic('www.gstatic.com'),
  cloudflare('speed.cloudflare.com');

  const FreezeProbeHost(this.host);

  final String host;
}
