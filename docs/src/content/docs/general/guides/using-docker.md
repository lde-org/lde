---
title: Using Docker
order: 3
---

Every release of lde has Docker images. They come with lde, a C compiler, CMake and git, so packages with C code should work out of the box.

| Image                        | Based on                              |
| ---------------------------- | ------------------------------------- |
| `ghcr.io/lde-org/lde:slim`   | Debian, without what most do not need |
| `ghcr.io/lde-org/lde:debian` | Debian                                |
| `ghcr.io/lde-org/lde:alpine` | Alpine, with musl                     |

These are always the newest release. To stay on one, put its version in front, like `v0.11.2-slim`. For the newest build of `master`, use `nightly-slim`.

The image runs `lde`, so what you put behind it is a command of lde:

```sh
docker run --rm -v .:/app -w /app ghcr.io/lde-org/lde:slim test
```

## Docker Compose

This is a small web server which counts its visitors in Redis. Compose starts both.

```sh
lde new ./visits --language lua --type blank && cd visits
lde add rocks:luasocket rocks:redis
```

```lua src/init.lua
local redis = require("redis")
local socket = require("socket")

io.stdout:setvbuf("line") -- Otherwise the log only shows up later.
local database = redis.connect(os.getenv("REDIS_HOST") or "127.0.0.1", 6379)
local server = assert(socket.bind("0.0.0.0", 8080))
print("Listening on http://localhost:8080")

while true do
	local client = server:accept()
	client:receive("*l")
	local body = "Visit number " .. database:incr("visits") .. "\n"
	client:send("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " .. #body .. "\r\n\r\n" .. body)
	client:close()
end
```

```yaml compose.yml
services:
  app:
    image: ghcr.io/lde-org/lde:slim
    command: run --watch
    init: true
    working_dir: /app
    ports:
      - "8080:8080"
    environment:
      REDIS_HOST: redis
    volumes:
      - .:/app
      - target:/app/target
      - lde:/root/.lde
    depends_on:
      - redis

  redis:
    image: redis:8-alpine

volumes:
  target:
  lde:
```

Start it, and open `http://localhost:8080`:

```sh
docker compose up
```

- `redis` is the name of the service, and other services reach it by that.
- `target` is a volume, as what lde builds in the container may not work on your machine.
- `lde` is a volume with everything lde has downloaded. Keep it to cache lde's downloads.
- `init: true` lets the server stop at once, and not after ten seconds.

> [!NOTE]
> On Linux, files that lde makes in your project from inside the container belong to root, like `lde.lock`. Run `lde sync` once on your machine before, and they are yours.

### After a change

Your code is mounted into the container, and [`--watch`](/docs/runtime/features/watch-mode) starts the server again when you save a file.

If your system does not tell the container about changes, restart it yourself:

```sh
docker compose restart app
```

### Other commands

```sh
docker compose run --rm app test
docker compose run --rm app add json
```

## For production

To make a production image that doesn't have a compiler or anything the standard lde images bring, just copy the result of a `lde compile` into a new image.

```dockerfile Dockerfile
FROM ghcr.io/lde-org/lde:slim AS build
WORKDIR /app
COPY . .
RUN lde compile --outfile /server

FROM debian:bookworm-slim
COPY --from=build /server /usr/local/bin/server
CMD ["server"]
```

```text .dockerignore
target
```

This results in a tiny 79MB image (78 MB being debian), versus the lde image above being 600MB!

In `compose.yml`, build it instead of mounting your code:

```yaml compose.yml
services:
  app:
    build: .
    ports:
      - "8080:8080"
    environment:
      REDIS_HOST: redis
    depends_on:
      - redis

  redis:
    image: redis:8-alpine
```

```sh
docker compose up --build
```

> [!TIP]
> Use the same system for both images. What was built on `alpine` does not run on Debian, and the other way around.
