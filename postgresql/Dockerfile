FROM postgres:15-alpine

# Install repmgr and common tools
RUN apk add --no-cache bash curl ca-certificates tzdata grep sed coreutils \
    && apk add --no-cache --repository http://dl-cdn.alpinelinux.org/alpine/v3.18/main postgresql15-client postgresql15 && rm -rf /var/cache/apk/*

# Copy entrypoint and template
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY repmgr.conf.template /etc/repmgr.conf.template
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 5432

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["postgres"]
