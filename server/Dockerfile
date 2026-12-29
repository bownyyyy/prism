FROM node:24-bookworm-slim
WORKDIR /srv/prism
ENV NODE_ENV=production PRISM_BIND=0.0.0.0
COPY package.json package-lock.json ./
COPY node_modules ./node_modules
COPY bot/*.mjs bot/LICENSE.orca ./bot/
COPY app ./app/
COPY core ./core/
USER node
EXPOSE 7421
HEALTHCHECK --interval=20s --timeout=5s CMD ["node","-e","fetch('http://127.0.0.1:7421/healthz').then(r=>process.exit(r.ok?0:1))"]
CMD ["node","core/main.mjs"]
