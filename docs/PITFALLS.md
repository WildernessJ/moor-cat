# Pitfalls — Moor Cat

## App Review asks about VPN features
Apple's automated scan flagged 1.0.0 as possible VPN software (2026-12-20). The likely trigger is
the `100.64.0.0/10` App Transport Security exception (ADR-0017) and the "VPN" and "Tailscale"
text in `AppModel.swift` and `SignInView.swift`. The app has no NetworkExtension code. Keep the
no-VPN answer in Notes under App Review Information for each version. If Apple asks again, give
the same answer: the app makes no VPN, and the user's own VPN only lets the phone reach their
server.
