# Версия базового образа зафиксирована: с alpine:latest одна и та же ревизия
# репозитория в разные дни собиралась в разные образы.
ARG ALPINE_VERSION=3.23
FROM --platform=$BUILDPLATFORM alpine:${ALPINE_VERSION} AS package
ARG TARGETARCH
ARG TARGETVARIANT
# Клиентский ferrum берётся из приватного релиза `client` по токену
# (BuildKit-секрет ferrum_token): в слои и кэш он не попадает. FERRUM_COMMIT
# сверяется с version.txt релиза, чтобы образ не собрался на другом ядре,
# если релиз успели пересобрать.
ARG FERRUM_RELEASE_REPO=Medium1992/ferrum-client-build
ARG FERRUM_RELEASE_TAG=client
ARG FERRUM_COMMIT=
RUN apk add --no-cache curl jq
RUN --mount=type=secret,id=ferrum_token,required=true set -eu; \
    case "$TARGETARCH/$TARGETVARIANT" in \
      amd64/*) asset=ferrum-client-linux-amd64 ;; \
      arm64/*) asset=ferrum-client-linux-arm64 ;; \
      arm/v7) asset=ferrum-client-linux-armv7 ;; \
      arm/v5) asset=ferrum-client-linux-armv5 ;; \
      *) echo "unsupported architecture: $TARGETARCH/$TARGETVARIANT" >&2; exit 1 ;; \
    esac; \
    api="https://api.github.com/repos/${FERRUM_RELEASE_REPO}"; \
    gh() { curl -fsSL --retry 5 --retry-all-errors \
      -H "Authorization: Bearer $(cat /run/secrets/ferrum_token)" \
      -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }; \
    gh -H "Accept: application/vnd.github+json" "$api/releases/tags/${FERRUM_RELEASE_TAG}" > /tmp/release.json; \
    fetch() { id=$(jq -r --arg n "$1" '.assets[] | select(.name == $n) | .id' /tmp/release.json); \
      [ -n "$id" ] || { echo "release has no $1" >&2; exit 1; }; \
      gh -H "Accept: application/octet-stream" "$api/releases/assets/$id" -o "/tmp/$1"; }; \
    fetch version.txt; fetch sha256sums.txt; fetch "$asset"; \
    if [ -n "$FERRUM_COMMIT" ]; then \
      grep -qx "commit=$FERRUM_COMMIT" /tmp/version.txt || { echo "release is not ferrum $FERRUM_COMMIT:" >&2; cat /tmp/version.txt >&2; exit 1; }; \
    fi; \
    (cd /tmp && grep " $asset\$" sha256sums.txt | sha256sum -c -); \
    install -Dm755 "/tmp/$asset" /final/usr/local/bin/xray
COPY entrypoint.sh lib.sh /final/
COPY web /final/www
COPY scripts /final/scripts
COPY LICENSE LICENSE-FERRUM /final/usr/share/licenses/ferrum-remnasub-ros/
RUN chmod 0755 /final/entrypoint.sh /final/lib.sh /final/www/cgi-bin/api /final/scripts/*.sh

FROM --platform=linux/amd64 alpine:${ALPINE_VERSION} AS linux-amd64
FROM --platform=linux/arm64 alpine:${ALPINE_VERSION} AS linux-arm64
FROM --platform=linux/arm/v7 alpine:${ALPINE_VERSION} AS linux-armv7
FROM --platform=linux/arm/v5 scratch AS linux-armv5
ADD rootfs.tar /

FROM ${TARGETOS}-${TARGETARCH}${TARGETVARIANT}
ARG TARGETARCH
ARG TARGETVARIANT
COPY --from=package /final /
RUN if [ "$TARGETARCH" = amd64 ] || [ "$TARGETARCH" = arm64 ]; then \
      apk add --no-cache busybox-extras ca-certificates iproute2 jq nftables openssl tzdata; \
    elif [ "$TARGETARCH/$TARGETVARIANT" = arm/v7 ]; then \
      apk add --no-cache busybox-extras ca-certificates iproute2 iptables iptables-legacy jq openssl tzdata; \
      ln -sf /usr/sbin/iptables-legacy /usr/sbin/iptables; \
      ln -sf /usr/sbin/iptables-legacy-save /usr/sbin/iptables-save; \
      ln -sf /usr/sbin/iptables-legacy-restore /usr/sbin/iptables-restore; \
    fi
EXPOSE 80
VOLUME ["/etc/xray"]
ENTRYPOINT ["/entrypoint.sh"]
