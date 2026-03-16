
## 1 — Approach 1 — Separate Compose Files

### File Structure

```
project/
├── docker-compose.dev.yml
├── docker-compose.prod.yml
├── Dockerfile
└──  index.js
```

### `docker-compose.dev.yml`

```yaml
services:
  node-app:
    container_name: express-node-app-container
    build: .
    volumes:
      - .:/app:ro        # hot-reload
    ports:
      - "4000:3000"
    environment:
      - NODE_ENV=development
    env_file:
      - ./.env
```

### `docker-compose.prod.yml`

```yaml
services:
  node-app:
    container_name: express-node-app-container
    build: .
    ports:
      - "4000:3000"
    environment:
      - NODE_ENV=production      # no volumes
    env_file:
      - ./.env
```

### Running Each Environment

```bash
# Development
docker-compose -f docker-compose.dev.yml up -d

# Production
docker-compose -f docker-compose.prod.yml up -d
```

> The `-f` flag tells Docker Compose which file to use instead of the default `docker-compose.yml`.

### ⚠️ Problem with This Approach

Most content is duplicated across both files (`container_name`, `build`, `ports`, `env_file`).
Changing the port means editing it in **two places**.

---

## 2 — Approach 2 — Base File + Overrides

### Idea

Extract all shared config into a base file. Each environment file contains **only what is different**.

### File Structure

```
project/
├── docker-compose.yml          ← shared base
├── docker-compose.dev.yml      ← development only
├── docker-compose.prod.yml     ← production only
├── Dockerfile
└── index.js
```

### `docker-compose.yml` — Shared Base

```yaml
services:
  node-app:
    container_name: express-node-app-container
    build: .
    ports:
      - "4000:3000"
    env_file:
      - ./.env
```

### `docker-compose.dev.yml` — Additions Only

```yaml
services:
  node-app:
    volumes:
      - .:/app:ro
    environment:
      - NODE_ENV=development
```

### `docker-compose.prod.yml` — Additions Only

```yaml
services:
  node-app:
    environment:
      - NODE_ENV=production
```

### Running with Multiple `-f` Flags

```bash
# Development: merge base + dev override
docker-compose -f docker-compose.yml -f docker-compose.dev.yml up -d

# Production: merge base + prod override
docker-compose -f docker-compose.yml -f docker-compose.prod.yml up -d

# Force rebuild the image
docker-compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build
```

### How Merging Works

- Docker Compose reads files **left to right**
- Keys in later files override keys in earlier files
- Keys that only exist in the base are kept as-is
- Keys that only exist in the override are added
- Lists such as `volumes` and `environment` are **merged, not replaced**

---

## 3 — The nodemon Problem in Production

Even after separating compose files, the Dockerfile still runs:

```dockerfile
RUN npm install   # installs everything including nodemon!
```

**Why is this a problem?**
- Inflates the production image size unnecessarily
- `nodemon` is a development tool and has no place in production
- The fix: `npm install --only=production` installs only `dependencies` and skips `devDependencies`

---

## 4 — Solution A — ARG in Dockerfile

### Idea

`ARG` is a build-time variable that **only exists during `docker build`** and is not available in the running container.
We use it to conditionally switch the install command per environment.

### Dockerfile

```dockerfile
FROM node:22
WORKDIR /app
COPY package*.json .

ARG NODE_ENV
RUN if [ "${NODE_ENV}" = "production" ]; \
    then npm install --only=production; \
    else npm install; \
    fi

COPY . .
EXPOSE 3000
CMD ["npm", "start"]
```

| Line | What it does |
|------|-------------|
| `ARG NODE_ENV` | Declares a build-time variable |
| `if [ "${NODE_ENV}" = "production" ]` | Shell conditional evaluated at build time |
| `npm install --only=production` | Production: skips devDependencies |
| `else npm install` | Development: installs everything |

> **ARG vs ENV:** `ARG` exists only during the build. `ENV` persists into the running container. Use `ARG` for build decisions and `ENV` for runtime config.

### Passing ARG from Compose

```yaml
# docker-compose.dev.yml
services:
  node-app:
    build:
      context: .
      args:
        - NODE_ENV=development
    volumes:
      - .:/app:ro
    environment:
      - NODE_ENV=development
    command: npm run start-dev     # overrides CMD in the Dockerfile
```

```yaml
# docker-compose.prod.yml
services:
  node-app:
    build:
      context: .
      args:
        - NODE_ENV=production
    environment:
      - NODE_ENV=production
    command: npm run start
```

> **`build: context: .`** is the same as `build: .` but allows adding `args:`.  
> **`command:`** in compose overrides the `CMD` instruction in the Dockerfile.

---

## 5 — Solution B — Multi-Stage Dockerfile

### Idea

The cleanest and most industry-standard solution.
A single Dockerfile contains **multiple named stages**, each built independently with no shell scripting needed.

### Option 1 — Two Independent Stages

```dockerfile
# ─── Development Stage ───────────────────────────────
FROM node:22 AS development
WORKDIR /app
COPY package*.json .
RUN npm install                    # all dependencies
COPY . .
EXPOSE 3000
CMD ["npm", "run", "start-dev"]

# ─── Production Stage ────────────────────────────────
FROM node:22 AS production
WORKDIR /app
COPY package*.json .
RUN npm install --only=production  # production only
COPY . .
EXPOSE 3000
CMD ["npm", "start"]
```

### Option 2 — Shared Base Stage (Best Practice ✅)

```dockerfile
# ─── Base Stage (shared) ─────────────────────────────
FROM node:22 AS base

# ─── Development Stage ───────────────────────────────
FROM base AS development
WORKDIR /app
COPY package*.json .
RUN npm install
COPY . .
EXPOSE 3000
CMD ["npm", "run", "start-dev"]

# ─── Production Stage ────────────────────────────────
FROM base AS production
WORKDIR /app
COPY package*.json .
RUN npm install --only=production
COPY . .
EXPOSE 3000
CMD ["npm", "start"]
```

**Why use a base stage?**
- Switching the base image (e.g. `node:22` to `node:22-alpine`) requires changing **one line only**
- Any shared setup steps are written once and inherited by all stages

### Targeting a Stage from Compose

```yaml
# docker-compose.dev.yml
services:
  node-app:
    build:
      context: .
      target: development          # build only up to the development stage
    volumes:
      - .:/app:ro
    environment:
      - NODE_ENV=development
    command: npm run start-dev
```

```yaml
# docker-compose.prod.yml
services:
  node-app:
    build:
      context: .
      target: production           # build only up to the production stage
    environment:
      - NODE_ENV=production
    command: npm run start
```

> **`target:`** tells Docker to stop building at the named stage and ignore everything after it.  
> Production builds **never execute** any development-stage instructions.

### Verifying the Result

```bash
# Run with a forced rebuild
docker-compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build

# Exec into the container and verify
docker exec -it express-node-app-container bash
root@container:/app# ls node_modules | grep nodemon
# (nothing returned — nodemon is not installed in production ✅)
```
