# The machine a self-hosted job runs on: GitHub's own runner, inside the
# Ubuntu release `ubuntu-latest` runs (26.04, gcc 15.2 — the toolchain the
# gates' recorded figures were last judged with), as an unprivileged user.
# One container per job (the runner is registered --ephemeral), so nothing a
# job leaves behind reaches the next one. Built by .github/runner/install.sh;
# what it is for and how it is run: .github/runner/README.md.
#
# The image holds what the hosted image provides and the gates use (git, gh,
# jq, python3, gcc, strace, sudo, ...). It does NOT hold the gate's own
# toolchain — gcc-multilib, wasi-sdk, wasmtime: that is
# .github/actions/blitz-gate-setup's, installed by every job that runs the
# gate, as on a hosted runner, so there is one copy of it to keep
# (tools/lint_gate_workflows.sh W3).

FROM ubuntu:26.04@sha256:d66b366dac61b575bee2aef07e9c26e8070096fbe84a3d4d3eb0da069b5d76db

# The official release, checked against the SHA-256 its release notes publish
# (https://github.com/actions/runner/releases/tag/v<version>). install.sh
# downloads it and checks it once; this checks the copy it was handed.
ARG RUNNER_VERSION=2.338.2
ARG RUNNER_SHA256=baebf204307bac6193480852732f0aba2ae97b6c5597c244f4d5558390147c40

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 LC_ALL=C.UTF-8

# openssh-client: git pushes over ssh with the merge train's deploy key
# (merge-train.yml `land`, GIT_SSH_COMMAND). git only RECOMMENDS it, and
# --no-install-recommends leaves it out; without it `land` gets to its first
# push and stops at "ssh: not found", after the whole gate has passed.
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends \
      ca-certificates curl git gh jq python3 gcc g++ make libc6-dev binutils \
      sudo xz-utils zstd unzip file strace util-linux procps tzdata \
      openssh-client \
      libicu78 libkrb5-3 libssl3t64 zlib1g liblttng-ust1t64
# clang as the hosted image has it: clang-21 is its default of 20/21/22
# (runner-images toolset-2604.json, "default_version"), the one `clang`
# names. test/api_test_no_dead_fallthrough.sh uses it as an oracle and
# fails without it. libclang-rt-21-dev is its AddressSanitizer runtime, which
# truth by execution links every program with (tools/asan_truth.py); the gate
# setup action installs it too, so a job on an image built before this line
# has it as well. The lists are refreshed in this RUN, not read off the layer
# above: that layer is cached, and once a package it lists is rotated out of
# the archive, an install from its lists stops at a 404
# (tools/lint_gate_workflows.sh W10).
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends clang-21 libclang-rt-21-dev \
 && ln -s /usr/bin/clang-21 /usr/local/bin/clang \
 && ln -s /usr/bin/clang++-21 /usr/local/bin/clang++
# The package lists stay, as on a hosted image: a workflow step may
# `apt-get install` without an update first (stop-chain-platforms.yml does).

# The last line is what the runner's .NET needs. Its own
# bin/installdependencies.sh is not used: it names libicu by version and
# knows no release this new (it asks for libicu79, which 26.04 does not have).

# uid 1001, as on a hosted runner. sudo without a password, as there: the
# gate-setup action installs its toolchain with it. It is root inside this
# container only — no host path is writable from here (README "Security").
RUN useradd -m -u 1001 -s /bin/bash runner \
 && echo 'runner ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/runner \
 && chmod 0440 /etc/sudoers.d/runner

COPY actions-runner-linux-x64-${RUNNER_VERSION}.tar.gz /tmp/runner.tgz
RUN echo "${RUNNER_SHA256}  /tmp/runner.tgz" | sha256sum -c - \
 && mkdir -p /home/runner/actions-runner \
 && tar -xzf /tmp/runner.tgz -C /home/runner/actions-runner \
 && rm /tmp/runner.tgz \
 && chown -R runner:runner /home/runner

COPY entrypoint.sh /usr/local/bin/blitz-runner-entrypoint

USER runner
WORKDIR /home/runner/actions-runner
ENTRYPOINT ["/usr/local/bin/blitz-runner-entrypoint"]
