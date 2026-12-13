# Test image only: the production database image plus the tools the backup scripts use.
FROM postgres:18.7-bookworm@sha256:e742a2668255221388004f3a42b6150a2103f5054ab3a4a93ae9e4f01e551c35
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends age openssh-server openssh-client git openssl >/dev/null && rm -rf /var/lib/apt/lists/*
