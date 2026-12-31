FROM ubuntu:24.04
ARG DEBIAN_FRONTEND=noninteractive
ARG TARGETARCH
ARG NODE_VERSION=24.14.1
# jq, sudo, unzip and zip are on GitHub's runners, and workflows call them without installing them.
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git build-essential docker.io iptables iproute2 xz-utils jq sudo unzip zip && test -x /usr/sbin/iptables-legacy && rm -rf /var/lib/apt/lists/*
RUN case "$TARGETARCH" in amd64) arch=x64 ;; arm64) arch=arm64 ;; *) exit 1 ;; esac && \
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${arch}.tar.xz" | tar -xJ --strip-components=1 -C /usr/local
COPY .build/gr-engine /usr/local/bin/gr-engine
ENTRYPOINT ["/usr/local/bin/gr-engine"]
