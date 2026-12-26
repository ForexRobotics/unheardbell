# Contributing

Thanks for helping. Unheard Bell is small on purpose: a bash front end over restic, and a few scripts for the receiver.

## Before you start

- Read [README.md](README.md). Pay special attention to "How it works" and the safety rules for manifests.
- Security problems: don't open an issue. See [SECURITY.md](SECURITY.md).
- Contributions are accepted under the [CLA](CLA.md). Sign off your commits (`git commit -s`); sign-off plus a pull request is your agreement.

## Rules that keep backups trustworthy

- **The host can't delete history.** Never add a code path that prunes or forgets snapshots from a host. That belongs on the receiver.
- **Preview, then apply.** Anything that writes to production must go through a plan, and must check `--expect` (or the ssh-gate `expect`).
- **Nothing secret in output.** Show `.env` key names and never values. Don't put passwords on command lines.
- **Fail closed.** A missing store, an unreadable manifest, or a manifest writable by someone other than root stops the run.

## Dev loop

```bash
shellcheck -S warning unheardbell/host/unheardbell unheardbell/host/*.sh unheardbell/server/*.sh tests/*.sh
# on a throwaway VM (needs root, MySQL/MariaDB, php-cli, apache2-utils):
sudo MYSQL_ROOT_ARGS="-uroot" bash tests/e2e.sh                     # from this tree
# or build a wheel, pip install it into /opt/unheardbell, then: sudo UHB_MODE=pip UHB_PIP_BIN=/opt/unheardbell/bin bash tests/e2e.sh
```

CI runs both, from source and from the wheel, on Ubuntu 22.04 and 24.04.

## AI-assisted contributions

These are welcome, in the same spirit as kevward: a human reviews every change, and CI must pass. Say in the pull request which parts an AI wrote.
