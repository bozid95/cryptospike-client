# ==========================================
# Stage 1: Build Frontend (Vite + React)
# ==========================================
FROM public.ecr.aws/docker/library/node:22-alpine AS frontend-builder
WORKDIR /app/web

COPY web/package*.json ./
RUN npm install

COPY web/ ./
RUN npm run build

# ==========================================
# Stage 2: Build Backend Dependencies (Alpine / musl)
# ==========================================
FROM public.ecr.aws/docker/library/node:22-alpine AS backend-builder
WORKDIR /app/server

# Compiler tools for native better-sqlite3 addon
RUN apk add --no-cache python3 make g++

COPY server/package*.json ./
COPY server/prisma ./prisma/
COPY server/prisma.config.ts ./
RUN npm install

COPY server/ ./
RUN npx prisma generate \
    && rm -rf \
      node_modules/typescript \
      node_modules/ts-node \
      node_modules/@types \
      node_modules/.cache \
      /root/.npm

# ==========================================
# Stage 3: Production Runner (Lightweight Alpine)
# ==========================================
FROM public.ecr.aws/docker/library/node:22-alpine AS runner
WORKDIR /app

# Install Nginx, curl, openssl, and bash (required by docker-entrypoint.sh)
RUN apk add --no-cache nginx curl openssl bash \
    && mkdir -p /run/nginx /var/www/html

# Copy backend & precompiled Alpine native dependencies
COPY --from=backend-builder /app/server ./server/

# Copy frontend build to Nginx webroot
COPY --from=frontend-builder /app/web/dist /var/www/html/

# Nginx configuration (Alpine uses /etc/nginx/http.d/)
COPY nginx.conf /etc/nginx/http.d/default.conf

# Entrypoint script
COPY docker-entrypoint.sh /app/docker-entrypoint.sh
RUN chmod +x /app/docker-entrypoint.sh

EXPOSE 80 3030

ENTRYPOINT ["/app/docker-entrypoint.sh"]
