# Publishing and licensing

This source copy starts with a fresh Git history and contains only scripts and documentation. No DSM `.pat` files, extracted firmware, packages, disk images, downloaded kernel source, generated modules, logs, or the separate `synodecrypt` checkout are included.

Before publishing:

1. Review the staged file list with `git ls-files` and `git diff --cached --stat`.
2. Scan staged text for passwords, tokens, private keys, internal hostnames, and personal details. Rotate any real credential that was ever exposed elsewhere.
3. Keep the Unlicense limited to original scripts and documentation. Keep GPL-2.0 notices on the C helpers and third-party copyright and license notices intact. Do not assume one license applies to every Synology component: Synology's published open source projects use different licenses.
4. Keep firmware, packages, boot images, generated disks, runtime logs, and private configuration out of the repository, including Git history.

The `.gitignore` is a safeguard, not a substitute for reviewing `git ls-files` before each push. For any source copied from another project, verify its origin and license separately. [Synology's open source project](https://sourceforge.net/projects/dsgpl/) says to consult the license and copyright files of each project. [GitHub's guidance on sensitive data](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository) explains why deleting a file after a push does not remove it from history.

The original scripts and documentation use [the Unlicense](../UNLICENSE). The C helpers marked `SPDX-License-Identifier: GPL-2.0` retain [GPL-2.0-only](../LICENSES/GPL-2.0-only.txt). The NVMe panel helper adapted from RR is excluded; if you supply your own local copy, check and preserve its license before distributing it.

The operator supplied the redacted screenshots under `docs/images/` for documentation. The Unlicense does not claim ownership of Synology's interface or other third-party visual elements shown in them.

The scripts contain model-specific patches and experimental boot behavior. Whether a particular use or redistribution is permitted depends on the software involved and applicable terms. This document does not grant rights to third-party material.
