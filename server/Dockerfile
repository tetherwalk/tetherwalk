# The room relay as a container.
# Build from the repository root:  docker build -t coop-relay server
# To publish, upgrade and roll back: deploy/relay.sh. A quick local run: docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges \
#                                  --memory 1g -p 127.0.0.1:7777:7777 -p 127.0.0.1:7777:7777/udp coop-relay
# Plain TCP, one JSON message per line, plus the voice forwarder on UDP, same port number (docs/protocol.md). Only Node's standard library: no npm install.
# Rooms live in memory. With STATE_FILE set (deploy/compose.yml does it, on a volume at /state) an orderly stop writes them there for the
# next start; nothing else is written, so a read-only root filesystem works. SIGTERM (docker stop) exits in under a second.
FROM node:22-alpine
WORKDIR /app
COPY index.mjs admin.mjs server.mjs tls.mjs health.mjs restart.mjs deliveries.mjs pairkeys.mjs voice.mjs healthcheck.mjs ./
# The container is the public relay: longer room codes and the viewer channel only for the room's players
ENV PORT=7777 HOST=0.0.0.0 CODE_LENGTH=6 VIEW_KEY=required
EXPOSE 7777 7777/udp
RUN mkdir /state && chown node:node /state
USER node
HEALTHCHECK --interval=30s --timeout=6s --start-period=5s --retries=3 CMD ["node", "healthcheck.mjs"]
CMD ["node", "index.mjs"]
