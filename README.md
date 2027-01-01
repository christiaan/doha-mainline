# This repository has moved

The mainline Linux port of Android for the Motorola Moto G8 Plus (`doha`) is now a
branch of the ROM's repository:

**[christiaan/lineage-23-amogus_doha, branch `lineage-24.0-mainline`](https://github.com/christiaan/lineage-23-amogus_doha/tree/lineage-24.0-mainline)**

It has the same folders and the whole history of this repository, and everything that came
after it. This copy stops at 27 December 2026 and is no longer updated.

- **Don't build or install from this old copy.** The new README starts with what can go wrong:
  emergency calls don't work, installing erases the phone, and it can leave a phone
  that doesn't start any more.
- Questions and problems: open an issue
  [there](https://github.com/christiaan/lineage-23-amogus_doha/issues), with "mainline" in
  the title.
- The phone, GPS and fingerprint services are still in
  [qcom-open-daemons](https://github.com/christiaan/qcom-open-daemons).

To switch an existing clone:

```
git remote set-url origin https://github.com/christiaan/lineage-23-amogus_doha.git
git fetch origin lineage-24.0-mainline
git switch -c lineage-24.0-mainline FETCH_HEAD
```

The licences didn't change; see `LICENSE` and `LICENSES/`.
