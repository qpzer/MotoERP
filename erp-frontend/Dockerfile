# syntax=docker/dockerfile:1

FROM node:26.13.0-alpine AS build
WORKDIR /app

COPY erp-frontend/package.json erp-frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund

COPY erp-frontend/ ./
RUN npm run build

FROM nginx:1.28.0-alpine

COPY deploy/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html

EXPOSE 80

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -O /dev/null http://127.0.0.1/ || exit 1
