# Preserve the upstream Qdrant binary, configuration, SBOM and recovery entrypoint.
# The glibc runtime supplies patched libraries without unrelated Debian tools.
ARG QDRANT_IMAGE
FROM ${QDRANT_IMAGE} AS upstream
FROM cgr.dev/chainguard/wolfi-base@sha256:b7787f1d3f29dcfb48730372d3515391ac3b218723201a765c94949922676099
# OpenSSL 4.0.4-r0 fixes CVE-2026-107494 and CVE-2026-124709; the explicit versions fail the build if it is missing.
RUN apk add --no-cache libunwind bash ca-certificates tzdata 'openssl-4.0-libssl>=4.0.4-r0' 'openssl-4.0-libcrypto>=4.0.4-r0'
COPY --from=upstream /qdrant/qdrant /qdrant/qdrant
COPY --from=upstream /qdrant/qdrant.spdx.json /qdrant/qdrant.spdx.json
COPY --from=upstream /qdrant/config /qdrant/config
COPY --from=upstream /qdrant/entrypoint.sh /qdrant/entrypoint.sh
WORKDIR /qdrant
ENV TZ=Etc/UTC RUN_MODE=production
EXPOSE 6333 6334
CMD ["./entrypoint.sh"]
