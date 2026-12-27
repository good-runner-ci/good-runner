# syntax=docker/dockerfile:1
FROM ubuntu:24.04 AS build

ARG IYI_VERSION=0.22.0
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update -qq \
  && apt-get install -y -qq curl ca-certificates gcc libc6-dev git \
  && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL "https://raw.githubusercontent.com/iyilang/iyi/v${IYI_VERSION}/install.sh" \
  | IYI_VERSION="${IYI_VERSION}" IYI_PREFIX="/usr/local/iyi" sh

ENV PATH="/usr/local/iyi/bin:${PATH}"

WORKDIR /src
COPY iyi.mod iyi.sum ./
COPY wire ./wire
COPY coordinator ./coordinator
COPY cmd/coordinator ./cmd/coordinator
# Nothing here builds it; `iyi mod tidy --check` needs every requirement's importer.
COPY cmd/good_runner_app ./cmd/good_runner_app
COPY db ./db

RUN mkdir -p /out \
  && iyi mod tidy --check \
  && iyi build cmd/coordinator/main.iyi -o /out/coordinator --no-color

FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq \
  && apt-get install -y -qq ca-certificates tzdata \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=build /out/coordinator /app/coordinator
COPY db/migrations /app/db/migrations
COPY coordinator/public /app/public

ENV GOOD_RUNNER_PUBLIC_DIR=/app/public
ENV PORT=8080
EXPOSE 8080

ENTRYPOINT ["/app/coordinator"]
