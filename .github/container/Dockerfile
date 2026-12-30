FROM docker.io/library/alpine:3.25.1@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e

ARG TARGETARCH
COPY --chmod=0555 linux/${TARGETARCH}/epazote /usr/local/bin/epazote
COPY --chmod=0555 linux/${TARGETARCH}/tini-static /sbin/tini-static
COPY tini.LICENSE /usr/share/licenses/tini/LICENSE
WORKDIR /etc/epazote
ENV EPAZOTE_CONFIG=/etc/epazote/epazote.yml
EXPOSE 9080
USER 65532:65532
ENTRYPOINT ["/sbin/tini-static", "--", "/usr/local/bin/epazote"]
