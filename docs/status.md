# What was tried, and on what

All of it on 2026-12-31, on one arm64 machine with 20 cores (Ubuntu 24.04, Docker 29).

| What | Result |
| --- | --- |
| `run kueue` | pass in 3 minutes |
| `run slinky` | pass in 5 minutes; also after an upgrade in place that replaced all of Slurm's nodes |
| `run slurm` | pass in 1 minute |
| `run full` | pass in 7 minutes |
| `run machines` on nodes that a Slurm job holds | pass in 3 minutes, on containers that stand in for machines (`dev/machines.sh`) |
| the same with hosts named in `HOSTS` | pass, same stand-ins |
| a run stopped in the middle; the Slurm job cancelled in the middle, and with the cluster up | every node as before: files, network, firewall, processes, mounts, kernel settings |
| a stamp of one's own with a chart, manifests and two tests, made as docs/stamps.md says | works |
| five faults planted into the scheduling tests | all five found |
| aicr for x86-64, run through an emulator | writes the same lock files |

## Not tried yet

- **A cluster on x86-64.** The downloads for it are pinned, the images exist for it, and aicr makes the same bundle, but no cluster was started.
- **The GitHub workflow.** It was checked with actionlint, not started.
- **Real machines, and a real Slurm cluster.**
- **Real GPUs** (`GPUS=real`, aicr's GPU operator and DRA driver).

## Known

- **Slinky 1.2.5 leaves replaced nodes `down` after an upgrade** until somebody resumes them. The stamp `slinky` sets `ReturnToService=2`, which avoids it.
- **aicr 1.5.0 tolerates every taint by default,** so a Slurm node can land on the control plane. The stamp sets `acceleratedNodeTolerations`.
- **Two or three clusters on one machine** use up the kernel's file watchers (`fs.inotify.max_user_instances`), and then pods of all of them fail. `up` warns before that.
