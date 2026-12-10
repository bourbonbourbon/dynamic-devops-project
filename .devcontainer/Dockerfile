FROM mcr.microsoft.com/devcontainers/base:resolute

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
    && apt-get install -y curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --chmod=755 hadolint-wrapper /usr/local/bin/hadolint

ARG TARGETARCH
RUN case "${TARGETARCH}" in \
      amd64) KIND_ARCH=amd64 ;; \
      arm64) KIND_ARCH=arm64 ;; \
      *) echo "Unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o /usr/local/bin/kind \
      "https://kind.sigs.k8s.io/dl/v0.33.0/kind-linux-${KIND_ARCH}" \
    && chmod +x /usr/local/bin/kind \
    && test -x /usr/local/bin/hadolint \
    && /usr/local/bin/kind --version
