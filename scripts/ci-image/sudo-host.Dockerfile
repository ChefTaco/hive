# The disposable root host of the developer rehearsals and the recovery CI job
# (scripts/suite/sudo-host.sh). CI pulls the prebuilt image pinned by digest in sudo-host.json
# (built by .github/workflows/ci-images.yml); without a matching pin, it is built from this recipe.
# Its build context is this file and scripts/ci-apt-install.sh (scripts/ci-image/sudo-host-image.sh).
FROM node:24.22.3-slim@sha256:dc26ae92c9fb15cf6b1d63e20f0944b2efe0f115b20e00be48fb23fceb061c54 AS node
RUN node -e 'require("node:fs").writeFileSync("/node-roots.pem", require("node:tls").rootCertificates.join("\n") + "\n")'
FROM ubuntu:24.04@sha256:fe81560990fae86dc4743202b2cb4d3df98d0bcf949173cecef15ce1127ef852
COPY --from=node /usr/local/bin/node /usr/local/bin/node
# Bootstrap HTTPS from the same immutable image already trusted for the Node binary.
# Ubuntu's distribution signing keys and package signature checks remain unchanged.
COPY --from=node /node-roots.pem /etc/ssl/certs/ca-certificates.crt
COPY ci-apt-install.sh /usr/local/sbin/hive-ci-apt-install
# Each apt attempt has a wall-clock limit and the next one starts on another mirror, so a mirror
# that stalls mid-transfer costs at most one attempt instead of the whole job.
RUN printf 'Acquire::Retries "3";\nAcquire::http::Timeout "30";\nAcquire::https::Timeout "30";\nAPT::Update::Error-Mode "any";\nAPT::Install-Recommends "false";\n' > /etc/apt/apt.conf.d/99hive-ci-network \
    && printf 'https://mirrors.kernel.org/ubuntu\tpriority:0\nhttps://archive.ubuntu.com/ubuntu\tpriority:1\nhttps://security.ubuntu.com/ubuntu\tpriority:2\n' > /etc/apt/hive-ci-mirrors.txt \
    && printf 'https://mirrors.mit.edu/ubuntu-ports\tpriority:0\nhttps://ports.ubuntu.com/ubuntu-ports\tpriority:1\n' > /etc/apt/hive-ci-ports-mirrors.txt \
    && sed -E -i 's#https?://(archive|security)\.ubuntu\.com/ubuntu/?#mirror+file:/etc/apt/hive-ci-mirrors.txt#g; s#https?://ports\.ubuntu\.com/ubuntu-ports/?#mirror+file:/etc/apt/hive-ci-ports-mirrors.txt#g' /etc/apt/sources.list.d/ubuntu.sources \
    && HIVE_CI_APT_DISPOSABLE=image-build HIVE_CI_APT_UPDATE_SECONDS=90 HIVE_CI_APT_INSTALL_SECONDS=240 DEBIAN_FRONTEND=noninteractive \
      bash /usr/local/sbin/hive-ci-apt-install \
      openssh-server openssh-client sudo jq curl ca-certificates openssl sqlite3 git util-linux procps xz-utils python3 iproute2 diffutils findutils \
    && rm -rf /var/lib/apt/lists/* /usr/local/sbin/hive-ci-apt-install \
    && useradd --create-home --shell /bin/bash deploy \
    && printf 'deploy ALL=(ALL:ALL) ALL\nDefaults:deploy timestamp_timeout=0\n' > /etc/sudoers.d/deploy && chmod 440 /etc/sudoers.d/deploy \
    && sed -i '/secure_path/d' /etc/sudoers && mkdir -p /run/sshd
