# To do before a first release

Items that need the maintainer, a campus, or a decision.

## Testing

- [ ] **Live-verify GVE.** Use a read-only GVE account and run the live-verify checklist in [docs/data-sources.md](docs/data-sources.md). Record the results.
- [ ] **Live-verify AV-System-Metrics.** Use an AVSM API token. Write an AVSM checklist like the GVE one (none exists yet), run it and record the results.
- [ ] After both are recorded, update the "available for live testing" labels in `app/lib/ui/screens/setup_wizard/wizard_common.dart`, README.md, docs/data-sources.md, docs/security/network-calls.md, docs/security/service-accounts.md and docs/dev/vendor-apis.md. Then adjust `unrecordedLiveTestClaims` in `tool/src/docs_check.dart`.
- [ ] **Anonymized sample data.** Get real-world room names, hostnames, GVE device types and a schedule export. Use them to check the CSV presets and default naming patterns; the presets are guesses until then.
- [ ] **Network sign-off.** Get network and security team approval and a lab subnet. Run a real sweep to check ICMP, ARP and the IEEE downloads on Windows.
- [ ] **Manual accessibility test.** Run the NVDA and Narrator procedure in ACCESSIBILITY.md and fill in [docs/accessibility/manual-test-record.md](docs/accessibility/manual-test-record.md).
- [ ] **README screenshots.** Take them from demo mode on the fictional Tallowmere campus.

## Publishing

- [ ] **Repository home.** Decide where it will live and confirm the app identifier (currently `org.avdisasterresponse`).
- [ ] Replace the `<repository URL>` placeholder in SECURITY.md.
- [ ] **Code-signing certificate.** Releases are unsigned until one is available, so Windows SmartScreen may warn.
- [ ] **Repository settings.** Turn on private vulnerability reporting, the dependency graph and code scanning.
- [ ] Push and confirm the first CI run passes.

## Dependencies and licensing

- [ ] **IEEE OUI licensing.** Confirm the terms with IEEE. The vendor lists are downloaded on request and not bundled until then.
- [ ] **AV-System-Metrics.** Merge LICENSE into the `monitoring_dashboard` branch or tag a release, then update the `avsm_client` pin in packages/adr_sources/pubspec.yaml.
- [ ] **License policy.** CLAUDE.md rule 5 allows MIT, BSD, Apache-2.0, Zlib, ISC and public domain. `tool/check_licenses.dart` also passes Unlicense, CC0-1.0 and MPL-2.0. Decide which list is the policy and make the two match.

## Decisions

- [ ] docs/dev/vendor-apis/gve.md cites a third-party repository named "UofM-AV-Devices-Tool". Decide whether that fits the campus-neutral rule (CLAUDE.md rule 4).
