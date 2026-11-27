FROM alpine:latest

LABEL org.opencontainers.image.title="rotating-tor-http-proxy" \
      org.opencontainers.image.description="HTTP/HTTPS proxy backed by HAProxy and a pool of rotating Tor/Privoxy instances" \
      org.opencontainers.image.source="https://github.com/yucenh/rotating-tor-http-proxy" \
      org.opencontainers.image.licenses="MIT"

ENV \
    # sets the number of tor instances (1..40)
    TOR_INSTANCES=10 \
    # sets the interval (in seconds, >= 600) to rebuild tor circuits
    TOR_REBUILD_INTERVAL=1800 \
    # optional delay (in seconds, 0..30) between starting each Tor instance
    TOR_START_STAGGER=0 \
    # optional URL used to log each proxy's external IP after circuit rebuild (set empty to disable)
    IP_CHECK_URL=https://checkip.amazonaws.com

EXPOSE 3128/tcp 4444/tcp

COPY tor.cfg privoxy.cfg haproxy.cfg start.sh bom.sh /

RUN apk --no-cache --no-progress --quiet upgrade && \
    apk --no-cache --no-progress --quiet add tor bash privoxy haproxy curl sed && \
    #
    # directories and files
    mv /tor.cfg /etc/tor/torrc && \
    mv /privoxy.cfg /etc/privoxy/config.templ && \
    mv /haproxy.cfg /etc/haproxy/haproxy.cfg.default && \
    chmod +x /start.sh /bom.sh && \
    mkdir -p /var/local/tor /var/local/privoxy && \
    chown -R tor: /var/local/tor && \
    chown -R privoxy: /var/local/privoxy && \
    #
    # cleanup
    rm -rf /etc/tor/torrc.sample \
           /etc/privoxy/*.new \
           /etc/logrotate.d/privoxy \
           /var/cache/apk/* \
           /usr/share/doc \
           /usr/share/man/ \
           /usr/share/info/* \
           /var/cache/man/* \
           /tmp/* \
           /etc/fstab \
           /etc/init.d /lib/rc /etc/conf.d /etc/inittab /etc/runlevels /etc/rc.conf \
           /etc/sysctl* /etc/modprobe.d /etc/modules /etc/mdev.conf /etc/acpi && \
    # files like /etc/shadow-, /etc/passwd-
    find / -xdev -type f -regex '.*-$' -exec rm -f {} +

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD curl -fsS http://127.0.0.1:4444/ >/dev/null || exit 1

CMD ["/start.sh"]
