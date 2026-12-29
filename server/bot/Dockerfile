ARG CODEX_SOURCE=registry
FROM node:24-bookworm-slim AS registry
RUN npm install --ignore-scripts --no-audit --no-fund --prefix /opt/codex @openai/codex@0.180.0 \
  && BIN=$(find /opt/codex/node_modules/@openai -type f -name codex -path '*/vendor/*' | head -n 1) \
  && test -n "$BIN" && cp "$BIN" /usr/local/bin/codex && chmod 755 /usr/local/bin/codex

FROM node:24-bookworm-slim AS vendor
COPY --chmod=755 codex /usr/local/bin/codex

FROM ${CODEX_SOURCE} AS selected
RUN codex --version | grep -Fx 'codex-cli 0.180.0'

FROM node:24-bookworm-slim
COPY --from=selected /usr/local/bin/codex /usr/local/bin/codex
RUN cp /usr/share/common-licenses/Apache-2.0 /usr/local/share/LICENSE.codex
WORKDIR /srv/prism
COPY bot/codex.mjs bot/orca.mjs bot/runner.mjs bot/secrets.mjs bot/client.mjs bot/LICENSE.orca ./bot/
ENV NODE_ENV=production
USER node
EXPOSE 8321
CMD ["node","bot/runner.mjs"]
