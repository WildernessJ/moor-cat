---
status: Accepted
date: 2026-12-19
deciders: Jason (issue #132, 2026-12-19); Claude
phase: —
---

# ADR-0017: Plain HTTP only to a server on the local network, after a warning

## Context

Moor Cat accepted only `https://` addresses with a certificate that iOS trusts. Meerkat's Docker
image serves plain HTTP. Many self-hosters reach it on their own network, at an address like
`http://192.168.1.20:8080` or `http://meerkat.local:8080`, and Moor Cat refused them.

Every request carries the API token, and a password sign-in sends the password. Over the
internet, plain HTTP exposes both to every network on the way. On the user's own network, only
devices on that network can read them.

Two parts decide which plain-HTTP addresses can work:

- `ServerURL` (`MoorCat/Meerkat/MeerkatClient.swift`), the only constructor of a server address.
- App Transport Security (ATS), which iOS applies to every `URLSession` request.

Apple's documentation for `NSAllowsLocalNetworking` says that iOS 17 and later no longer allow IP
addresses by default. It does not say which IP addresses, so we measured.

### Measurement, iOS 26 simulator, 2026-12-19

A scratch app on the iPhone 17 simulator fetched each URL with `URLSession`, under three
`Info.plist` variants. The server was `python3 -m http.server` on this Mac. Error -1022 is ATS
refusing the load. Other errors (-1001 timeout, -1003 no such host, -1009 no route) come after
ATS let the load through.

| Host | No exception | `NSAllowsLocalNetworking` | `NSAllowsArbitraryLoads` |
| --- | --- | --- | --- |
| `192.168.81.186` (this Mac) | loaded | loaded | loaded |
| `10.255.255.1`, `172.16.0.1`, `172.31.255.1`, `169.254.10.10` | -1001 | -1001 | not run |
| `172.32.0.1`, `192.169.0.1`, `1.1.1.1` | -1022 | -1022 | not run |
| `100.64.0.1`, `100.127.255.1` (Tailscale range) | -1022 | -1022 | -1001 |
| `[fda6:…]` (this Mac's ULA), `[fe80::…%25en0]` | loaded | loaded | loaded |
| `[fc00::1]`, `[fd00::1]`, `[fe80::1]` | -1009 | -1009 | not run |
| `[2606:4700:4700::1111]` | -1022 | -1022 | not run |
| `Mac-Attack.local` | loaded | loaded | loaded |
| `mac-mini-m4` (no dot, found through the `lan` search domain) | loaded | loaded | loaded |
| `mac-mini-m4.lan` | -1022 | -1022 | loaded |
| `meerkat.home.arpa`, `meerkat.internal` | -1022 | -1022 | -1003 |
| `example.com` | -1022 | -1022 | loaded |
| `192.168.81` (shorthand), `0300.0250.0121.0272` (octal) | -1022 | -1022 | not run |

ATS treats private IPv4, link-local, unique-local IPv6, `.local` and dotless names as local, with
or without the key. It refuses `.lan`, `.home.arpa`, `.internal` and `100.64/10` unless the app
allows arbitrary loads. A `NSExceptionDomains` entry also works: `100.64.0.0/10` (a CIDR range,
iOS 17 and later) or `lan` with `NSIncludesSubdomains` let those through. We did not choose
either.

## Decision

`ServerURL` accepts `http://` only when the host is local. The rule is the pure function
`ServerURL.isLocal(host:)`:

- IPv4 `10/8`, `172.16/12`, `192.168/16` and link-local `169.254/16`, written as four decimal
  numbers with no leading zeros.
- IPv6 `fc00::/7` (unique local) and `fe80::/10` (link-local), as bracketed literals.
- Names that end in `.local` (Bonjour).
- Names with no dot that start with a letter, such as `nas`.

Every other `http://` address is refused. An address with no scheme still gets `https://`.
Stored credentials decode through the same rule.

The app declares `NSAllowsLocalNetworking` and no other ATS exception. ATS on iOS 26 does not
need it, but Apple asks for it as a declaration of intent.

Before the first request to an `http://` server, sign-in shows an alert. It says that the
password or API token and the contacts cross the network unencrypted, that another device on
the same network can read them, and that an `https://` address is better. Nothing is sent until
the user taps Sign In Anyway. Settings shows "Not encrypted" under an `http://` server.

The rule accepts only hosts that ATS loads with the chosen setting:

- **Private and link-local IPv4, unique-local and link-local IPv6.** Routers do not forward them
  to the internet, so the traffic stays on networks the user is on.
- **`.local`.** Multicast DNS answers it only on the local link.
- **Dotless names.** Home routers and NAS boxes give them out. A dotless name can also resolve
  through a DNS search domain to a public host. ATS allows it in either case, so the rule follows
  ATS here.
- **Not `.lan`, `.home.arpa`, `.internal`.** They are local by convention, but ATS refuses them.
  A user can type the IP address or the dotless name.
- **Not `100.64/10` (Tailscale).** Tailscale encrypts this traffic between devices, but ATS
  refuses the range, and the same range is carrier-grade NAT at some providers. A Tailscale user
  can use a MagicDNS short name (dotless) or `https://` with a Tailscale certificate.
- **Not loopback (`127.0.0.1`, `[::1]`).** No Meerkat runs on the iPhone.

ADR-0006 still holds. Plain HTTP adds no encryption, and HTTPS through `URLSession` stays the
only encryption in transit.

## Alternatives considered

- **A: any `http://` address, after the same warning.** Needs `NSAllowsArbitraryLoads`, which
  App Review asks to justify. A token sent over the internet in plain text is readable on every
  network on the way, and one tap on the warning would allow it.
- **B: `https://` only (no change).** Keeps the token encrypted on every network. Turns away the
  self-hosters who run Meerkat's Docker image as it ships.
- **C: also `100.64/10`, `.lan`, `.home.arpa` and `.internal`, through `NSExceptionDomains`.**
  Measured to work. More ATS surface, and `100.64/10` is not always the user's own network. Can be
  added later with its own entry if users ask.

## Consequences

- **Positive:** Meerkat's Docker image works on a home network with no reverse proxy.
  `http://` to a public host is refused by `ServerURL`, and ATS refuses it again.
- **Negative / trade-offs:** on an `http://` server, any device on the same network can read the
  token, the password at sign-in, and the contacts. The warning shows once, at sign-in. The
  Settings label stays. A dotless name that a search domain resolves to a public host sends plain
  HTTP over the internet; ATS allows it too.

## Confirmation

- `CredentialInputTests` in `MoorCatTests/MeerkatClientTests.swift` list accepted and refused
  hosts and addresses, `http://` to a public host among them.
- `appTransportSecurityAllowsOnlyLocalNetworking` checks that the built app's `Info.plist` holds
  only `NSAllowsLocalNetworking = true` under `NSAppTransportSecurity`.
- A sign-in to a plain-HTTP Meerkat on the local network works on the phone, with the warning
  (#132).

## Links

- Issue: #132.
- Related ADRs: ADR-0006 (export compliance).
