# Publishing and licensing

This public repository starts with a fresh Git history and contains only source scripts, C helpers, documentation, and redacted documentation screenshots. It must **never** include DSM `.pat` files, extracted firmware (`zImage`, `rd.gz`, `model.dtb`, `hda1.tgz`), `.spk` packages, prebuilt `.ko` modules, disk images, downloaded kernel source, decryption keys/extractors, runtime logs, or credentials.

## Pre-push checklist

Run these checks before committing or pushing any change:

1. **Review every tracked and staged file**:
   ```bash
   git ls-files
   git diff --cached --stat
   ```
2. **Scan for secrets, personal details, private IPs, and real hardware MACs**:
   ```bash
   git grep -nEi '(192\.168\.|10\.[0-9]+\.|172\.(1[6-9]|2[0-9]|3[01])\.|password|secret|token|BEGIN .*PRIVATE KEY|keys\.json)' || true
   ```
   Use RFC 5737 documentation IP addresses (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`) and locally administered example MACs (`525400...`) in all examples. Rotate any real credential that was ever exposed elsewhere.
3. **Verify zero binary firmware or build artifacts are staged**:
   Confirm no `.pat`, `.spk`, `.ko`, `.img`, `.qcow2`, `.ROM`, `.txz`, `.tgz`, `zImage*`, or `rd.gz` files appear in `git status` or `git ls-files`.
4. **Verify syntax**:
   ```bash
   find scripts ds920/scripts ds923/scripts -name '*.sh' -print0 | xargs -0 -n1 bash -n
   python3 -m compileall -q scripts ds920/scripts ds923/scripts
   ```

`.gitignore` is a safeguard, not a substitute for inspecting `git ls-files` before pushing. Remember that deleting a sensitive or copyrighted file in a later commit does not remove it from Git history (see [GitHub's guidance on removing sensitive data](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository)).

## Licensing and third-party boundaries

- **Original scripts and documentation**: dedicated to the public domain under [the Unlicense](../UNLICENSE).
- **C helpers (`scripts/build/fbcon/*.c`, `*.h`)**: files carrying `SPDX-License-Identifier: GPL-2.0` remain under [GPL-2.0-only](../LICENSES/GPL-2.0-only.txt). Keep all SPDX headers and license texts intact.
- **Omitted third-party adaptations**: the NVMe storage panel helper adapted from RR (`scripts/core/nvme-storage-panel.sh`) is excluded and `.gitignore`d. If you supply your own local copy, verify and preserve its original license before redistributing it.
- **Synology open-source and proprietary components**: do not assume one license covers all Synology components. [Synology's open source project](https://sourceforge.net/projects/dsgpl/) instructs users to consult the license and copyright files inside each package. No license in this repository grants rights to Synology software or third-party material.
- **Redacted screenshots (`docs/images/`)**: supplied by the operator for documentation with identifying details redacted and metadata stripped. The Unlicense does not claim ownership of Synology's user interface, trademarks, or third-party visual elements shown in them.
- **Trademarks**: *Synology*, *DSM*, *DS920+*, and *DS923+* are trademarks of Synology Inc. This project is independent and not endorsed by Synology.

Whether a particular use, extraction, or modification of third-party software is permitted depends on the software involved and applicable terms in your jurisdiction.
