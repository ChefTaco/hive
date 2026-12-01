# Hive ingress. Caddy 2.11.9 is built from its published module with the dependency and Go
# toolchain fixes it was released without (deployment/caddy/go.mod and go.sum pin every
# module by version and checksum), then placed on the official Caddy 2.11.9 Alpine image.
# Smallstep certificates is pinned to its merged go-jose v4 compatibility commit until a tagged
# release includes it; crypto 0.92.0 and go-jose 4.1.9 remove the unsupported v3 dependency.
FROM --platform=$BUILDPLATFORM golang:1.26.11-alpine@sha256:ecb67f987aa1a57794c91d19ade7ae0209f2f0f5496aaef9e6ae85ddf92d02ab AS caddy
ARG TARGETOS
ARG TARGETARCH
ENV CGO_ENABLED=0 GOTOOLCHAIN=local GOFLAGS=-trimpath GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org
WORKDIR /src
COPY caddy/go.mod caddy/go.sum caddy/main.go ./
RUN go mod download && go mod verify
RUN GOOS=$TARGETOS GOARCH=$TARGETARCH go build -ldflags='-s -w' -o /out/caddy .

FROM caddy:2.11.9-alpine@sha256:0bbb055bda6793c999bde78b1b5ce3e89f829fb031af2cf50056ea1246559fee
# The rebuilt binary carries no privileged-port file capability, so it runs with ALL
# capabilities dropped on unprivileged port 8443. curl is unused (the healthcheck uses
# busybox wget); remove it and take patched Alpine packages. OpenSSL 3.5.9-r2 fixes
# CVE-2026-124709; the minimum versions fail the build if it is missing.
COPY --from=caddy /out/caddy /usr/bin/caddy
RUN apk del --no-cache curl && apk upgrade --no-cache && apk add --no-cache 'libssl3>=3.5.9-r2' 'libcrypto3>=3.5.9-r2' \
  && chown -R 1000:1000 /data /config
USER 1000:1000
ENV XDG_CONFIG_HOME=/data/config XDG_DATA_HOME=/data
HEALTHCHECK --interval=15s --timeout=3s CMD wget -q -O /dev/null http://127.0.0.1:8081/ready
CMD ["caddy", "run", "--config", "/config/Caddyfile", "--adapter", "caddyfile"]
