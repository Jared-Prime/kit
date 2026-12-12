# syntax=docker/dockerfile:1
FROM dhi.io/alpine-base:3.24-alpine3.24-dev@sha256:bddc9927bca43868e2e22f8e459f98d8bd3bd5ba8320d2975681f17985efaa9a AS sandbox

RUN addgroup -g 1000 sandbox  && \
    adduser -D -u 1000 -G sandbox -h /home/agent -s /usr/bin/bash agent

FROM dhi.io/bash:5-alpine@sha256:899f009dcdaaa18d10eaf3248d84be1b5e187d060b6925adfabf8aa537bb0b98 AS bash

FROM dhi.io/curl:8-alpine@sha256:2586d64f217ea360b2ef9ee54b274f9f07079f2aaa4d6c4f8b58aa8d040cd352 AS curl

FROM dhi.io/git:2-alpine@sha256:4b8028d5a4dbd0e6ae5208c10f262f06223da4dd6775565ab573da129c34a7dc AS git

FROM ghcr.io/j178/prek:0.6.1-alpine3.24@sha256:22c116b79d0741954e56fa0324af6cc3bccf28b086987dfbe8d14936ad3f7f8d AS prek

FROM sandbox AS jq

RUN apk add --no-cache jq

FROM sandbox AS rp

RUN apk add --no-cache ripgrep

FROM sandbox AS memory

ARG CBM_VERSION=0.13.0
ARG TARGETARCH

RUN apk add --no-cache cosign

# The release signs checksums.txt keylessly (Sigstore) from its release workflow:
# verify that signature, then verify the tarball against the signed checksums.
RUN case "${TARGETARCH}" in amd64|arm64) ;; *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; esac && \
    base="https://github.com/DeusData/codebase-memory-mcp/releases/download/v${CBM_VERSION}" && \
    asset="codebase-memory-mcp-linux-${TARGETARCH}-portable.tar.gz" && \
    mkdir /tmp/dl /tmp/cbm && \
    wget -q -P /tmp/dl "${base}/checksums.txt" "${base}/checksums.txt.bundle" "${base}/${asset}" && \
    cosign verify-blob \
      --bundle /tmp/dl/checksums.txt.bundle \
      --certificate-identity "https://github.com/DeusData/codebase-memory-mcp/.github/workflows/release.yml@refs/heads/main" \
      --certificate-oidc-issuer "https://token.actions.githubusercontent.com" \
      /tmp/dl/checksums.txt && \
    (cd /tmp/dl && grep "  ${asset}\$" checksums.txt | sha256sum -c -) && \
    tar -xzf "/tmp/dl/${asset}" -C /tmp/cbm codebase-memory-mcp LICENSE THIRD_PARTY_NOTICES.md && \
    /tmp/cbm/codebase-memory-mcp --version | grep -q "${CBM_VERSION}"

FROM dhi.io/node:26-alpine-dev@sha256:61a7547b392a0961c8094f23a909e75dccb670fc06bd5e01a5887c3c36a32c78 AS node

ARG NODE_VERSION=26.15
ARG PNPM_VERSION=12.29.0
ARG TYPESCRIPT_VERSION=7.0.2

ENV SHELL=/usr/bin/bash
ENV PNPM_HOME=/opt/pnpm
ENV PATH="${PNPM_HOME}/bin:${PATH}"

# The 26-alpine-dev tag floats on minor, so a digest bump fails here until the claims are updated
RUN node --version | grep -q "^v${NODE_VERSION}\."

RUN npx --yes "get-pnpm@latest" "${PNPM_VERSION}" \
 && pnpm --version | grep -q "^${PNPM_VERSION}$"

RUN pnpm add -g "typescript@${TYPESCRIPT_VERSION}" \
 && tsc --version | grep -q "Version ${TYPESCRIPT_VERSION}$"

FROM ghcr.io/astral-sh/uv:0.13.15-alpine@sha256:14d8fbfc2f3c249911943790d7f287b1e13ca0dd7589fde92ff869898ce58b08 AS uv

ARG PYTHON_VERSION=3.15

ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python
ENV PATH="/opt/uv/bin:${PATH}"

RUN mkdir -p /opt/uv/bin && \
    cp "$(command -v uv)" "$(command -v uvx)" /opt/uv/bin/ && \
    uv python install "${PYTHON_VERSION}" && \
    uv python list --only-installed | grep -q "cpython-${PYTHON_VERSION}" && \
    uv pip uninstall --python "$(uv python find "${PYTHON_VERSION}")" --break-system-packages pip && \
    ! "$(uv python find "${PYTHON_VERSION}")" -m pip --version

FROM sandbox AS tools

ENV SHELL=/usr/bin/bash
ENV PNPM_HOME=/opt/pnpm
ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python
ENV PATH="/opt/pnpm/bin:/opt/uv/bin:${PATH}"

COPY --from=bash /usr/lib/libreadline.so* /usr/lib/libncursesw.so* /usr/lib/
COPY --from=bash /bin/bash /usr/bin/bash
COPY --from=bash /bin/bash /bin/bash
COPY --from=curl /usr/lib/libcurl.so* /usr/lib/
COPY --from=curl /usr/lib/libnghttp2.so* /usr/lib/
COPY --from=curl /usr/lib/libcares.so* /usr/lib/
COPY --from=curl /usr/lib/libidn2.so* /usr/lib/
COPY --from=curl /usr/lib/libpsl.so* /usr/lib/
COPY --from=curl /usr/lib/libzstd.so* /usr/lib/
COPY --from=curl /usr/lib/libbrotlidec.so* /usr/lib/
COPY --from=curl /usr/lib/libbrotlicommon.so* /usr/lib/
COPY --from=curl /usr/lib/libunistring.so* /usr/lib/
COPY --from=curl /usr/bin/curl /usr/local/bin/curl
COPY --from=git /usr/bin/git /usr/local/bin/git
COPY --from=prek /usr/local/bin/prek /usr/local/bin/prek
COPY --from=jq /usr/lib/libjq.so* /usr/lib/
COPY --from=jq /usr/lib/libonig.so* /usr/lib/
COPY --from=jq /usr/bin/jq /usr/local/bin/jq
COPY --from=rp /usr/lib/libgcc_s.so* /usr/lib/
COPY --from=rp /usr/lib/libpcre2-8.so* /usr/lib/
COPY --from=rp /usr/bin/rg /usr/local/bin/rg
COPY --from=memory /tmp/cbm/codebase-memory-mcp /usr/local/bin/codebase-memory-mcp
COPY --from=node /usr/lib/libstdc++.so* /usr/lib/libgcc_s.so* /usr/lib/
COPY --from=node /usr/bin/node /usr/local/bin/node
COPY --from=node --chown=1000:1000 /opt/pnpm /opt/pnpm
COPY --from=uv --chown=1000:1000 /opt/uv /opt/uv

# sanity check copied binaries
ARG NODE_VERSION=26.15
ARG BASH_VERSION=5.3.9
ARG CURL_VERSION=8.23.0
ARG JQ_VERSION=1.8.2
ARG RG_VERSION=15.1.0
ARG GIT_VERSION=2.55.0
ARG PREK_VERSION=0.6.1
ARG CODEBASE_MEMORY_MCP_VERSION=0.13.0

RUN bash --version | grep -q "GNU bash, version ${BASH_VERSION}" && \
    curl --version | grep -q "curl ${CURL_VERSION}" && \
    git --version | grep -q "git version ${GIT_VERSION}" && \
    jq --version | grep -q "jq-${JQ_VERSION}" && \
    rg --version | grep -q "ripgrep ${RG_VERSION}" && \
    node --version | grep -q "^v${NODE_VERSION}\." && \
    prek --version | grep -q "prek ${PREK_VERSION}" && \
    codebase-memory-mcp --version | grep -q "codebase-memory-mcp ${CODEBASE_MEMORY_MCP_VERSION}"

ENTRYPOINT [ "bash" ]
