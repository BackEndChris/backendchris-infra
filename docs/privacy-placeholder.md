# Legal and privacy notes for the public placeholder

Prepared 2026-12-11. **Not legal advice.** What applies depends mainly on the country you live in, which is not recorded here.

## What the placeholder processes
| Data | Where | Kept |
| --- | --- | --- |
| Visitor IP address and request, only when Caddy logs an error | Server journal | About 15 days at most |
| Visitor IP address to serve the page | Memory, network | Not stored by us |
| IP addresses of SSH login attempts | Server security logs | Ubuntu defaults, about 4 weeks to 2 months |
| Whatever the host and DNS provider log themselves | Hetzner, Cloudflare | Their terms |
| Your certificate contact email | `caddy/.env`; sent to Let's Encrypt or ZeroSSL | While the account exists |

No cookies, device storage, analytics, forms, access log or third-party resources.

## Requirements
- **GDPR** (if you are in the EU, or target people there): IP addresses are treated as personal data, so a short privacy notice is needed (Art. 13): who you are and how to contact you, purpose (serving and securing the site), legal basis (legitimate interest, Art. 6(1)(f)), recipients (Hetzner as host), retention, rights, and the right to complain to a supervisory authority. The household exemption is unlikely to cover a public job-seeking site (an interpretation, not checked against case law).
- **Processor contract** (Art. 28) with Hetzner: conclude it in your Hetzner account if offered. Where exactly was not verified.
- **Imprint:** in Germany, `§18 MStV` (not verified from the source here) requires name and address for sites that are not purely personal or family, and `§5 DDG` applies to business-like services. Other countries differ.
- **Cookie consent:** not needed while nothing is stored on or read from the visitor's device (`§25 TDDDG` and equivalents).

## Draft notice (not on the site; needs your details and approval)
> **Privacy.** This page sets no cookies and uses no analytics. The server, hosted by Hetzner in Germany, processes your IP address to deliver the page. If an error occurs, it may be logged with your IP address for up to 15 days to keep the site secure (legitimate interest, Art. 6(1)(f) GDPR). Server logs of login attempts are kept longer. You may ask for access, correction, deletion or restriction, object, and complain to a data protection authority. Controller and contact: [name] — [email address].

## Before activation
1. Which country do you live in?
2. Publish a notice with contact details, or accept the risk, or wait. A legal notice may require your real name and address; nothing but `BackEndChris` is added without your instruction.

Sources read: GDPR articles 2, 3, 4, 6, 13, 28 (gdpr-info.eu copy), `§5 DDG` and `§25 TDDDG` (gesetze-im-internet.de).
