# Security policy

Verqis decides where people's traffic goes, so a security bug here can hurt
someone. Thank you for taking the time to report one privately.

## Reporting a vulnerability

Use GitHub's private reporting: **[Report a vulnerability](https://github.com/loklifay/verqis-client/security/advisories/new)**
(the Security tab of this repository). This applies to the desktop service in
[verqis-service](https://github.com/loklifay/verqis-service) as well.

Please do **not** open a public issue, discussion or pull request for it.

A useful report says:

- what an attacker can do, and from where (the same network, the server, a
  local unprivileged user, a crafted link or file)
- the version and platform, from About in the app
- steps or a proof of concept. Leave out real server addresses, keys and
  `vpn://` links. A throwaway server or a made-up config is enough.

## What happens next

This is a project maintained in spare time, so the promises are modest:

- a first answer usually within a week
- a fix in the next release, sooner for anything serious
- public disclosure once the fix is released, or after 90 days, whichever
  comes first, unless we agree otherwise
- credit in the advisory, if you want it.

There is no bug bounty.

## Supported versions

Only the latest release. Fixes are not backported. Versions follow the build
date (`YYYY.M.D`). The latest one is on the
[Releases](https://github.com/loklifay/verqis-client/releases/latest) page and
under Settings › About.

## Checking a download

Releases come only from the [Releases](https://github.com/loklifay/verqis-client/releases)
page. Each one is built by GitHub Actions, which signs a record of the commit
and the workflow behind every file:

```sh
gh attestation verify <file> --repo loklifay/verqis-client
```

`SHA256SUMS` lists the digest of every file. It catches a broken download and
says nothing about who built the file. The app checks its own updates against
a manifest signed with a key of the project.

## Scope

In scope:

- the app on every platform, and the console client
- the privileged desktop service (`verqis-service`) and its named pipe or
  socket
- the scripts the app runs on a user's server, and what they leave behind
  there
- the update path: the signed release manifest and the way the app and the
  service check it
- anything that leaks traffic, DNS, addresses or keys outside the tunnel when
  the app says it should not, kill switch and split tunnelling included
- the sealed diagnostic snapshot and the redaction of logs.

Out of scope:

- servers, gateways and accounts run by AmneziaVPN or by any other provider a
  user connects to
- weaknesses of the protocols themselves (WireGuard, AmneziaWG, XRay, IKEv2)
  rather than of how Verqis uses them
- attacks that need root or administrator rights on the user's own device
- missing hardening with no demonstrated impact.
