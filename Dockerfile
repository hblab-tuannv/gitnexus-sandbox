# syntax=docker/dockerfile:1
# Secure gitnexus CLI runner.
#
# Network access occurs ONLY during `docker build` (apt + npm install).
# All `docker run` invocations use --network=none — no data can leave.
#
# Base: Ubuntu 24.04 (Noble) — REQUIRED.
# @ladybugdb/core prebuilt native module links against GLIBCXX_3.4.32 (GCC 14).
# Debian Bookworm (node:22-slim) only has GLIBCXX_3.4.30 — will crash at runtime.
# Ubuntu 24.04 ships GCC 14 which provides GLIBCXX_3.4.32.
#
# Build:
#   docker build -t gitnexus-secure:latest .
#   docker build --build-arg GITNEXUS_VERSION=1.6.2 -t gitnexus-secure:1.6.2 .

FROM ubuntu:24.04

# Install Node.js 22 from NodeSource + native build tools
ARG NODEJS_VERSION=22
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl ca-certificates gnupg python3 make g++ git \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
       | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODEJS_VERSION}.x nodistro main" \
       > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

ARG GITNEXUS_VERSION=latest
RUN npm install -g gitnexus@${GITNEXUS_VERSION}

# World-writable so --user $(id -u) at runtime can write index data
RUN mkdir -p /data/gitnexus && chmod 777 /data/gitnexus

ENV GITNEXUS_HOME=/data/gitnexus \
    NODE_ENV=production

ENTRYPOINT ["gitnexus"]
