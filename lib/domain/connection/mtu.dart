/// The ceiling is the ordinary Ethernet frame, the floor is the minimum link
/// MTU of the family carried.
const int maximumMtu = 1500;
const int minimumMtuIpv6 = 1280;
const int minimumMtuIpv4 = 576;

int minimumMtuFor({required bool carriesIpv6}) =>
    carriesIpv6 ? minimumMtuIpv6 : minimumMtuIpv4;

/// The size set by hand is one for every server, so it takes the IPv4 floor.
/// A session whose address carries IPv6 is raised to [minimumMtuIpv6].
bool isMtuSetting(int size) => size >= minimumMtuIpv4 && size <= maximumMtu;
