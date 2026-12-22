FROM ubuntu:24.04 AS build
ARG DEBIAN_FRONTEND=noninteractive
ARG IYI_VERSION=0.22.0
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl build-essential xz-utils && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL "https://raw.githubusercontent.com/iyilang/iyi/v${IYI_VERSION}/install.sh" | IYI_VERSION="$IYI_VERSION" IYI_PREFIX=/opt/iyi sh
ENV PATH="/opt/iyi/bin:${PATH}"
WORKDIR /src
COPY . .
RUN iyi mod tidy --check && iyi build cmd/gr_engine/main.iyi -o /gr-engine --no-color

FROM ubuntu:24.04
ARG DEBIAN_FRONTEND=noninteractive
ARG TARGETARCH
ARG NODE_VERSION=24.14.1
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl git build-essential docker.io iptables iproute2 xz-utils && rm -rf /var/lib/apt/lists/*
RUN case "$TARGETARCH" in amd64) arch=x64 ;; arm64) arch=arm64 ;; *) exit 1 ;; esac && \
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${arch}.tar.xz" | tar -xJ --strip-components=1 -C /usr/local
COPY --from=build /gr-engine /usr/local/bin/gr-engine
ENTRYPOINT ["/usr/local/bin/gr-engine"]
