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

## Open question: imprint duty for a job-seeking portfolio
**Not settled.** No court decision or official guidance was found for a private person's portfolio used to look for work.

| For a duty | Against |
| --- | --- |
| `§18(1) MStV` exempts only purely personal or family purposes; presenting yourself to employers is arguably neither | Nothing is sold and no service is offered for payment |
| A portfolio advertises your professional services in a broad sense (`§5 DDG`, "geschäftsmäßig") | `§5 DDG` speaks of services usually offered for payment |

- Working assumption until you decide or get advice: publish name and a serviceable address (the cautious course).
- The neutral placeholder weakens the "professional" argument but does not settle the `MStV` question, and the privacy notice is needed either way.
- **Revisit before the portfolio launch**, when the content clearly addresses employers. Advice from a lawyer or the Verbraucherzentrale would settle it.

## How the pages are built
- Templates with placeholders: `legal/*.html.template` (German, with a short English summary).
- Your details: `/srv/legal/identity.env` on the server only (`root`, 600), written by you. Rendered by `server/render-legal.sh` into `/srv/legal/public` (`root` only).
- Caddy serves `/impressum` and `/datenschutz`, and will not start without both. After the launch it keeps serving them, so the Portfolio only links to them: one source for the details.
- The privacy text covers the placeholder only. Before the launch it must also cover what the Portfolio processes, and be reconciled with the Portfolio's own `/privacy` page.
- The privacy page states that Hetzner processes data on your behalf: **conclude the AVV before activation.**
- Rendered pages are public once the site is. Publishing your details needs your explicit approval at activation.

## Open decisions (owner)
1. Imprint address: your own; or a service address (paid, verify first that it is acceptable); or postpone public activation.
2. Contact email address, and its provider.
3. Conclude the AVV in the Hetzner account (you are doing this).
4. Certificate contact email: a dedicated address, or none and no ZeroSSL fallback.

Decided 2026-12-11: neutral placeholder text.

Sources: gesetze-bayern.de (`MStV §18`), gesetze-im-internet.de (`DDG §5`, `TDDDG §25`), gdpr-info.eu (a copy of the DSGVO), hetzner.com/legal/terms-and-conditions, letsencrypt.org/2025/06/26.
