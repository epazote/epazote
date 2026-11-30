FROM docker.io/library/alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

ARG TARGETARCH
COPY --chmod=0555 linux/${TARGETARCH}/epazote /usr/local/bin/epazote
COPY --chmod=0555 linux/${TARGETARCH}/tini-static /sbin/tini-static
COPY tini.LICENSE /usr/share/licenses/tini/LICENSE
WORKDIR /etc/epazote
ENV EPAZOTE_CONFIG=/etc/epazote/epazote.yml
EXPOSE 9080
USER 65532:65532
ENTRYPOINT ["/sbin/tini-static", "--", "/usr/local/bin/epazote"]
