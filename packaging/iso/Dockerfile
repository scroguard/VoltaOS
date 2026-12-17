FROM debian:13-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    xorriso \
    cpio \
    gzip \
    curl \
    ca-certificates \
    findutils \
    sed \
    coreutils \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
ENTRYPOINT ["/bin/bash"]
