/// A resolver anyone may use, named by its operator: the name is a brand and
/// reads the same in every locale.
typedef PublicResolver = ({String name, String primary, String secondary});

const List<PublicResolver> publicResolvers = [
  (name: 'Cloudflare', primary: '1.1.1.1', secondary: '1.0.0.1'),
  (name: 'Quad9', primary: '9.9.9.9', secondary: '149.112.112.112'),
  (name: 'AdGuard', primary: '94.140.14.14', secondary: '94.140.15.15'),
  (name: 'Google', primary: '8.8.8.8', secondary: '8.8.4.4'),
];
