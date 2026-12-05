FROM node:22-slim

WORKDIR /app
COPY presets.mjs routes.mjs weather.mjs briefing.mjs voice.mjs server.mjs ./

USER node
ENV NODE_ENV=production
EXPOSE 8080

CMD ["node", "server.mjs"]
