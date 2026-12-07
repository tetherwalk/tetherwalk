# The room relay as a container.
# Build from the repository root:  docker build -t coop-relay server
# Run (hardened):  docker run -d --restart unless-stopped --read-only --cap-drop ALL --security-opt no-new-privileges \
#                                  --memory 256m -p 7777:7777 -p 7777:7777/udp --name coop-relay coop-relay
# Plain TCP, one JSON message per line, plus the voice forwarder on UDP, same port number (docs/protocol.md). Only Node's standard library: no npm install.
# The relay writes nothing to disk (rooms live in memory), so a read-only root filesystem works. It handles SIGTERM (docker stop exits in under a second).
FROM node:22-alpine
WORKDIR /app
COPY index.mjs server.mjs voice.mjs healthcheck.mjs ./
ENV PORT=7777 HOST=0.0.0.0
EXPOSE 7777 7777/udp
USER node
HEALTHCHECK --interval=30s --timeout=6s --start-period=5s --retries=3 CMD ["node", "healthcheck.mjs"]
CMD ["node", "index.mjs"]
