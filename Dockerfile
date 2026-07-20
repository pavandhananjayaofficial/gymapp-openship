FROM node:20-alpine AS base

# Install tini for proper signal handling
RUN apk add --no-cache tini

# --------------- deps ---------------
FROM base AS deps
RUN apk add --no-cache libc6-compat
WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --prefer-offline --no-audit --no-fund

# --------------- builder ---------------
FROM base AS builder
WORKDIR /app

COPY --from=deps /app/node_modules ./node_modules
COPY . .

# Generate Keystone artifacts (Prisma client, GraphQL schema, types)
RUN npx keystone build --no-ui

# Build Next.js (standalone + static assets)
RUN npx next build

# Prune dev dependencies from node_modules — keep only what runtime needs
RUN npm prune --production

# --------------- runner (production) ---------------
FROM base AS runner
WORKDIR /app

ENV NODE_ENV=production
ENV NEXT_TELEMETRY_DISABLED=1

# Create non-root user
RUN addgroup -g 1001 -S nodejs \
 && adduser  -u 1001 -S nextjs -G nodejs

# Static assets
COPY --from=builder /app/public ./public

# Next.js standalone build (includes bundled server + dependencies)
COPY --from=builder --chown=nextjs:nodejs /app/.next/standalone ./
COPY --from=builder --chown=nextjs:nodejs /app/.next/static  ./.next/static

# Prisma engine + generated client (needed at runtime for migrations & queries)
COPY --from=builder --chown=nextjs:nodejs /app/node_modules/.prisma  ./node_modules/.prisma
COPY --from=builder --chown=nextjs:nodejs /app/node_modules/@prisma  ./node_modules/@prisma
COPY --from=builder --chown=nextjs:nodejs /app/node_modules/graphql  ./node_modules/graphql

# Migrations & schema (needed for `prisma migrate deploy`)
COPY --from=builder --chown=nextjs:nodejs /app/migrations     ./migrations
COPY --from=builder --chown=nextjs:nodejs /app/schema.prisma  ./schema.prisma

# Remove unnecessary files from the image
RUN rm -rf /app/.next/cache /tmp/* /var/tmp/*

# Drop to non-root
USER nextjs

EXPOSE 3000

ENV PORT=3000
ENV HOSTNAME="0.0.0.0"

# Health check — confirms the app responds on /api/health (or any lightweight route)
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD wget -qO- http://localhost:3000/api/health || exit 1

# Use tini as init so SIGTERM propagates correctly to Node.js
ENTRYPOINT ["/sbin/tini", "--"]

# Run migrations, then start the server
CMD ["sh", "-c", "npx prisma migrate deploy && node server.js"]
