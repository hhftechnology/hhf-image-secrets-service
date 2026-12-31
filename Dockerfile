ARG TARGETARCH
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS release-amd64
ADD --checksum=sha256:07da74902ea02b35acf06dd5e446e02fd8dd982f82ca06a0ae6c4e27a38d0cd4 https://github.com/openbao/openbao/releases/download/v2.7.4/openbao_2.7.4_linux_amd64.tar.gz /tmp/release.tar.gz

FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS release-arm64
ADD --checksum=sha256:983ce6e4c9bc431d2f8767f72286bb4989859c3526ecc30c529d2c36a7c098b8 https://github.com/openbao/openbao/releases/download/v2.7.4/openbao_2.7.4_linux_arm64.tar.gz /tmp/release.tar.gz

FROM release-${TARGETARCH} AS release
ARG TARGETARCH
COPY LICENSES/openbao-MPL-2.0-LICENSE /tmp/expected-license
RUN --network=none mkdir /out && tar -xzf /tmp/release.tar.gz -C /out bao LICENSE && \
    cmp /out/LICENSE /tmp/expected-license && \
    case "$TARGETARCH" in \
      amd64) echo '5c89a3f9548bcde54f33f2c55b7eb378814d100c63a7ce8f332ba9330f9ec04a  /out/bao' | sha256sum -c - ;; \
      arm64) echo '30f2fd577fdb9e90962761a2722e33d26f044963e16aaad790c2c63275412888  /out/bao' | sha256sum -c - ;; \
      *) exit 1 ;; \
    esac && chmod 0755 /out/bao

FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN addgroup -g 1000 bao && adduser -D -H -h /bao -u 1000 -G bao bao && \
    install -d -o 1000 -g 1000 -m 0700 /bao/config /bao/data
COPY --from=release /out/bao /usr/local/bin/bao
COPY LICENSES/ /usr/share/licenses/openbao/
LABEL org.opencontainers.image.title="HHF Secrets Service" \
      org.opencontainers.image.version="2.7.4" \
      org.opencontainers.image.upstream-source="https://github.com/openbao/openbao" \
      org.opencontainers.image.upstream-revision="d4c90227aed1b223f313500d5aaccef7c39fdc3f"
ENV HOME=/bao
USER 1000:1000
EXPOSE 8200/tcp
ENTRYPOINT ["/usr/local/bin/bao"]
CMD ["server", "-config=/bao/config/bao.hcl"]
