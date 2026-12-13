# Security Policy

## Supported versions

Only the latest release on the App Store (iPhone, iPad, Mac, Apple TV, Apple
Watch) and the `main` branch receive security fixes.

| Version | Supported |
|---------|-----------|
| 2.0.x   | Yes       |
| < 2.0   | No        |

## Reporting a vulnerability

Please **do not open a public issue** for security problems.

- Preferred: [report it privately on GitHub](https://github.com/ulm0/armpit/security/advisories/new)
  (Security tab → "Report a vulnerability").
- Or email **armpit@ulm0.com** with "SECURITY" in the subject.

Include the platform and app version, your Navidrome version, steps to
reproduce, and the impact you expect. You'll get an acknowledgement within
7 days and a status update at least every 14 days until it's resolved.
Fixes ship in an App Store update; with your permission you'll be credited
in the advisory and the release notes.

## Scope

In scope: the Armpit apps and code in this repository — credential storage
(Keychain, iCloud sync), server authentication and API keys, TLS and
self-signed certificate pinning, downloads and caches, and the website in
`site/`.

Out of scope: vulnerabilities in Navidrome or your own server, Apple
platforms and services, and third-party dependencies (report those upstream;
tell us too if Armpit is affected).
