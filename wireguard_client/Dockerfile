FROM alpine:3.21

RUN apk add --no-cache \
    wireguard-tools \
    wireguard-tools-wg-quick \
    iptables \
    iproute2 \
    bash \
    jq \
    bind-tools

COPY run.sh /run.sh
RUN chmod +x /run.sh

CMD [ "/run.sh" ]
