# What was tried, and on what

All of it on 2026-12-31, on one arm64 machine with 20 cores (Ubuntu 24.04, Docker 29).

| What | Result |
| --- | --- |
| @@ROWS@@ |

## Not tried yet

- **x86-64.** The downloads for it are pinned and every image is said to exist for it, but no run was made.
- **The GitHub workflow.** It was checked by reading, not started.
- **Real machines.** The stamp `machines` ran on containers that behave like machines (`dev/machines.sh`), with their own Slurm for the lease.
- **Real GPUs** (`GPUS=real`, aicr's GPU operator and DRA driver).
- `KUBERNETES=existing`.
