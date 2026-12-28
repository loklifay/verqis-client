# Contributing

Thank you for wanting to help. Before you write any code, a fair warning.

## Ideas first, code rarely

Verqis is built by one person with strong opinions about how it should look
and behave. **Pull requests are rarely merged as they are.** More
often a good one is read, closed, and its idea is reimplemented to fit the
rest of the code. This is not a judgement on your work. It is the cheapest way
to keep one consistent design.

What helps the most:

- **Bug reports** with steps to reproduce, the version and the platform.
  Use the [bug form](https://github.com/loklifay/verqis-client/issues/new/choose).
- **Ideas**, with the problem they solve rather than only the solution.
  Post them in [Discussions › Ideas](https://github.com/loklifay/verqis-client/discussions/new?category=ideas).
- **Better translations.** Apart from English and Russian, no native speaker
  has read them yet. A wording fix in `lib/l10n/app_<language>.arb` is the one
  pull request that needs no issue first. Keep the `{placeholders}` as they are.
- **Testing on hardware we lack**: routers, TVs, unusual Android builds,
  arm64 Linux, odd networks.

## If you still want to send a pull request

1. Open an issue first and wait for a "yes, go ahead". A pull request without
   one may be closed unread.
2. Keep it small and about one thing.
3. Run the gate before pushing: `dart run tool/check.dart` (format, analyzer,
   tests and the rest). Follow the style of the code around your change, and
   keep comments rare and short.
4. Every user-visible string goes into all the files in `lib/l10n/`. English
   is the template, and the other locales may stay in English if you cannot
   translate them.
5. Never put real server addresses, keys or `vpn://` links into code, tests,
   issues or screenshots.

## Licensing of contributions

Every contribution is made under the [Contributor License Agreement](CLA.md).
In short: you keep your copyright, and the project may distribute your work
under any licence it chooses, while it always stays available under an open
source one. You agree by ticking the box in the pull request.

## Security

Never report a vulnerability in a public issue or pull request. See
[SECURITY.md](SECURITY.md).
