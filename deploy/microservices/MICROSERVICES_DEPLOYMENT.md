# EduSHAMIIT Microservice Deployment & Scaling Architecture

EduSHAMIIT separates UI/TLS Edge, FastAPI Compute, Data Plane, LiveKit SFU, and LiveKit Egress into independent stateless/stateful services. Run everything on one VPS with the root `docker-compose.yml`, or split any tier onto dedicated nodes using the files in `deploy/microservices/`.

## Microservice Tiers

| Tier | Compose File | RAM Footprint | When to Split / Scale |
|---|---|---|---|
| **Edge / UI + Auto-TLS** | `docker-compose.edge.yml` | ~220 MB total | Multi-region UI hosting & instant Let's Encrypt HTTPS for custom domains |
| **FastAPI API Compute** | `docker-compose.api.yml` | ~380 MB (`API_WORKERS=2`) | Scale horizontally behind Edge/LB or tune `API_WORKERS` by vCPU |
| **Data Plane** | `docker-compose.data.yml` | ~380 MB | Pin Redis (`volatile-lru`) & Mosquitto near Postgres/Supabase |
| **LiveKit SFU** | `docker-compose.livekit.yml` | ~256–1024 MB | Dedicated low-latency UDP host for live classes & proctoring |
| **LiveKit Egress Worker** | `docker-compose.egress.yml` | ~512–1536 MB | **Always isolate under high recording load** (headless Chrome/FFmpeg CPU-heavy) |

## Deploying Standalone LiveKit Egress on a Dedicated Server

1. Copy `deploy/microservices/docker-compose.egress.yml`, `livekit/entrypoint_egress.sh`, and `.env` to the recording server.
2. Set in `.env`:
   - `LIVEKIT_WS_URL=wss://your-livekit-sfu-host`
   - `LIVEKIT_API_KEY` & `LIVEKIT_API_SECRET`
   - `REDIS_URL=<data-node-ip>:6379` (shared Redis with LiveKit SFU & API)
   - `S3_ENDPOINT`, `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `S3_BUCKET`
3. Start the worker:
   ```bash
   docker compose -f deploy/microservices/docker-compose.egress.yml up -d
   ```

## Custom Domain Lifecycle (GitHub Pages Replacement)

1. Platform Owner adds the institute's domain (Admin or Academic portal) in `/platform/domains` or Institute Configuration.
2. Backend inspects the active host dynamically (`/api/platform/domains/hosting-info`) — never hardcoding an IP or CNAME — and returns exact DNS `CNAME` / `A` / `TXT` instructions.
3. On a clean Edge node (`docker-compose.edge.yml`), Caddy validates every TLS handshake against `GET /api/public/tls-check?domain=<host>` (`On-Demand TLS`) and issues/renews Let's Encrypt certificates automatically.
4. Nginx serves `/usr/share/nginx/html/admin` or `/usr/share/nginx/html/academic` using `portal_map.conf` synced by the API, while `DynamicCustomDomainCorsMiddleware` + strict login guards lock every custom domain strictly to its assigned `institute_id`.
