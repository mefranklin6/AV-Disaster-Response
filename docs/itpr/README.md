# IT procurement review (ITPR)

This folder helps a campus review AV-Disaster-Response before deploying it.

| Document | What it gives you |
| --- | --- |
| [HECVAT-aligned answers](hecvat-answers.md) | Answers to the usual Higher Education Community Vendor Assessment Toolkit questions, grouped by area. |
| [Network calls](../security/network-calls.md) | Every outbound call, for firewall rules and the network team. |
| [Threat model](../security/threat-model.md) | Assets, actors, trust boundaries, threats and mitigations. |
| [Data flow](../security/data-flow.md) | Where data comes from and goes, as a diagram and as text. |
| [Data inventory](../security/data-inventory.md) | Every item stored, where, encrypted or not, and for how long. |
| [Service accounts](../security/service-accounts.md) | The least-privilege account each data source needs. |
| [Accessibility](../../ACCESSIBILITY.md) | WCAG 2.2 AA design and test notes, and a draft Accessibility Conformance Report (ACR). |
| [Security policy](../../SECURITY.md) | How to report a vulnerability, and which versions get fixes. |

## How to use it

1. Start from the HECVAT-aligned answers. They are not an official HECVAT submission: the project is open source, run by volunteers, and has no company behind it to sign one.
2. Answers marked **Campus** depend on how you deploy the app. Fill them in from your own environment.
3. Copy the answers you need into your campus's HECVAT template or review form. Each answer points to the document or code that backs it.
4. Check the answers against the exact release you will deploy. Use the SBOM and `SHA256SUMS.txt` attached to the release.
