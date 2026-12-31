# How we test

The method behind this repository, so that you can use it for your own scheduler and deployments.

## Three levels, the same command

| Level | Where | How long | What it finds |
| --- | --- | --- | --- |
| 1. Without a cluster | `make check` | under a minute | broken scripts, a tool list that changed by itself, versions that are not pinned |
| 2. Throwaway cluster | `./testbed run kueue`, on a laptop or in CI | minutes | charts that do not install, jobs that are placed wrongly, two tools that do not get along |
| 3. Real machines | `./testbed run machines` | minutes to hours | what only real nodes show: network, disks, other people's settings |

Most changes are decided on level 2. Level 3 is for a release, or when level 2 cannot show the thing.

## Rules that have paid off

1. **The cluster is made for the test, and it goes afterwards.** Nobody repairs a test cluster. If a test needs state, the stamp makes it.
2. **Everything has one version, written down.** Our own tools and images by checksum (`versions.env`), the installed charts by checksum in the stamp's
   `aicr.lock`. A run stops if it would install something else. An update is a commit that you can read, and take back.
3. **Test what a job sees, not what was installed.** "The pods are running" says little. "Two jobs want the same GPUs, and the second waits" says what
   the scheduler is for.
4. **Every "it waits" needs an "and otherwise it runs".** A job that never could have run also waits. So the test also starts the same job without the
   condition (`tests/kueue-together.sh`), or frees the place (`tests/kueue-queue.sh`).
5. **Break it on purpose once.** Before you trust a new test, switch off what it guards and see it fail.
6. **Clean up and check it with other eyes.** Compare a cleaned machine with one that was never used. Our own first removal here said "clean" and had
   left containers running; the comparison found it.
7. **No answer is not a good answer.** A test that asks "is there anything wrong?" passes when the cluster is dead. Ask first whether it is there.
8. **Say what was not tested.** A green result on simulated GPUs is not a result on GPUs.

## The loop while you work

`up` takes the time, so do it once. Then change, `install`, `test`, and repeat; `install` upgrades what is there. Before you open the pull request, do one `run`
from nothing, because that is what CI does, and an upgrade can hide a broken first install.
