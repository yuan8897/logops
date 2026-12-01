ARG BASE_IMAGE=nginx:stable-alpine
FROM ${BASE_IMAGE} AS configuration
ARG CONTAINER_PORT
COPY conf/nginx.conf /stage/nginx.conf
COPY conf/default.conf.template /stage/default.conf.template
RUN mkdir -p /tmp/nginx && \
    envsubst '${CONTAINER_PORT}' < /stage/default.conf.template > /tmp/nginx/default.conf && \
    nginx -t -c /stage/nginx.conf

FROM ${BASE_IMAGE} AS runtime
ARG CONTAINER_PORT
ENV CONTAINER_PORT=${CONTAINER_PORT} \
    NGINX_ENVSUBST_OUTPUT_DIR=/tmp/nginx \
    NGINX_ENVSUBST_FILTER=^CONTAINER_PORT$
COPY --from=configuration /stage/nginx.conf /etc/nginx/nginx.conf
RUN mkdir -p /tmp/nginx && chown nginx:nginx /tmp/nginx
USER nginx
EXPOSE ${CONTAINER_PORT}
HEALTHCHECK --interval=5s --timeout=3s --start-period=5s --retries=5 \
    CMD if command -v wget >/dev/null 2>&1; then wget -q -O /dev/null "http://127.0.0.1:${CONTAINER_PORT}/healthz"; else curl -fsS -o /dev/null "http://127.0.0.1:${CONTAINER_PORT}/healthz"; fi
CMD ["nginx", "-g", "daemon off;"]
