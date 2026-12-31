# One node of the Slurm in containers (lib/slurm.sh), with the packages as they were on the day SNAPSHOT.
ARG BASE=ubuntu:24.04
FROM ${BASE}
ARG SNAPSHOT
RUN apt-get update -q && apt-get install -y -q --no-install-recommends ca-certificates \
 && apt-get update -q --snapshot "$SNAPSHOT" \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends --snapshot "$SNAPSHOT" \
      slurmctld slurmd slurm-client slurm-wlm-basic-plugins munge procps iproute2 \
 && rm -rf /var/lib/apt/lists/* && useradd --create-home --shell /bin/bash user
COPY entry.sh /entry.sh
ENTRYPOINT ["/bin/bash", "/entry.sh"]
