# Security Policy

Unheard Bell holds the keys to your backups and can overwrite production data on restore, so we take vulnerabilities in it seriously.

## Reporting a vulnerability

**Please do not open a public issue for security problems.**

Preferred: use GitHub's private vulnerability reporting: **Security → Report a vulnerability** on <https://github.com/ForexRobotics/unheardbell/security/advisories>.

Alternatively, email **security@forexrobotics.jp** and **start the subject line with `[VULN]`** (mail without the tag gets no automatic acknowledgement). Include:

- a description of the issue and its impact
- steps to reproduce (a minimal PoC if possible; if you attach one, send it as a password-protected archive and the password in a separate mail)
- the version (`unheardbell --version`) and your OS

We aim to acknowledge reports within **5 business days** and to agree a disclosure timeline with you. We credit reporters who wish to be named.

## Scope

In scope:

- a host deleting or rewriting history on an append-only receiver
- reaching another host's repository
- a restore applying without a matching plan
- running code as root through a manifest or the ssh-gate
- secrets (passwords, keys, `.env` values) appearing in output, logs or job records
- writing outside the store when it is missing

Out of scope:

- vulnerabilities in restic, rest-server, the database tools, or your storage. Please report those upstream.
- anything that requires root on the receiver. Protect against that with storage-side snapshots and an off-site copy.
