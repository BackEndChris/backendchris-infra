# Legal and privacy assessment for the public placeholder

Prepared 2026-12-11. **Not legal advice**; several points could not be verified and are marked. The owner is resident in Germany, so DSGVO and German law apply. No personal name, address or contact detail belongs in this repository.

## What the placeholder processes
| Data | Where | Kept |
| --- | --- | --- |
| Visitor IP address and request, only when Caddy logs an error | Server journal | About 15 days at most (long-term check pending) |
| Visitor IP address to serve the page | Network, memory | Not stored by us |
| IP addresses of SSH login attempts | Server security logs | Ubuntu defaults, about 4 weeks to 2 months |
| Anything Hetzner or Cloudflare log themselves | Their systems | Their terms |
| Certificate contact email (optional) | `caddy/.env`; sent to the certificate authority | Let's Encrypt no longer stores it with the account (its post of 2025-06-26) |

No cookies, device storage, analytics, forms, access log or third-party resources. The visitor's browser never contacts Cloudflare for page content (DNS only) or the certificate authority.

## Findings
| Topic | Assessment | Confidence |
| --- | --- | --- |
| Privacy notice, DSGVO Art. 13 | Needed. Identity and contact of the controller, purpose, legal basis (Art. 6(1)(f)), recipients, retention, rights, right to complain. A pseudonym is unlikely to be enough | Good (statute) |
| `§18(1) MStV`: name and address | Applies to all telemedia not serving purely personal or family purposes. A public page addressed to employers probably is not purely personal, so assume it applies | Wording verified; application to a portfolio is a judgement, no source found |
| `§5 DDG`: imprint with email | Covers "geschäftsmäßige, in der Regel gegen Entgelt angebotene" services. A free placeholder with no offer is probably outside; a job-seeking portfolio is debatable | Wording verified; no guidance found |
| Address type | Must be one where legal documents can be served. A PO box is generally not accepted; whether a c/o or imprint service address is, was **not verified** | Low |
| Cookie consent, `§25 TDDDG` | Not needed: nothing is stored on or read from the device | Good |
| Data protection officer | Not required for one private person | General knowledge, not checked |
| Processor contract (AVV, Art. 28) with Hetzner | **Required** if DSGVO applies, since Hetzner hosts the visitors' IP data. Hetzner's terms (v2.0.1, section 6.2): not concluded automatically; offered through the customer account | Terms verified; exact menu path not |

## Information needed for the pages
- Full name of the controller.
- Postal address where documents can be served.
- A contact email address, preferably one used only for this.
- Fixed facts: host Hetzner Online GmbH, Industriestr. 25, 91710 Gunzenhausen; error logs up to 15 days; security logs longer; the data protection authority of the owner's federal state.

## Keeping personal details out of Git
Not built yet. The imprint and privacy pages would be written on the server into a root-owned folder outside the clone, mounted read-only into Caddy; the repository would hold only templates with placeholders. They are public on the website itself.

## Draft privacy notice (placeholders only)
> **Datenschutz / Privacy.** Controller: [name], [address], [email]. This page sets no cookies and uses no analytics. It is hosted on a server of Hetzner Online GmbH, Gunzenhausen, Germany, which processes data on my behalf. To deliver the page the server processes your IP address. If an error occurs, your IP address and the request may be logged for up to 15 days to keep the site secure and working (legitimate interest, Art. 6(1)(f) DSGVO). You may request access, rectification, erasure or restriction, object to this processing, and complain to a data protection authority: [authority, address].

A German version is needed as well.

## Open decisions (owner)
1. Imprint: publish name and address; or an imprint service address (paid, and verify first that it is acceptable); or postpone public activation; or accept the risk with a neutral page.
2. Contact email address.
3. Keep "Backend developer portfolio" on the placeholder, or use neutral text.
4. Conclude the AVV in the Hetzner account.
5. Certificate contact email: use the dedicated address, or leave it out and lose the ZeroSSL fallback.

Sources: gesetze-bayern.de (`MStV §18`), gesetze-im-internet.de (`DDG §5`, `TDDDG §25`), gdpr-info.eu (a copy of the DSGVO), hetzner.com/legal/terms-and-conditions, letsencrypt.org/2025/06/26.
