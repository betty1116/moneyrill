# The Go server as a small image. Build from the repository root (it embeds server/db/migrations):
#   docker build -f server-go/Dockerfile -t moneyrill-go:local .
# The web UI is built once (Node is needed only here) and compiled into the binary (-tags embedui).
FROM node:22-bookworm-slim AS ui
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM golang:1.27-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY embed.go ui_embed.go ui_none.go ./
COPY server ./server
COPY server-go ./server-go
COPY --from=ui /app/dist ./dist
RUN CGO_ENABLED=0 go build -tags embedui -trimpath -ldflags "-s -w" -o /out/moneyrill-server ./server-go/cmd/moneyrill-server

FROM gcr.io/distroless/static-debian12:nonroot
ARG COMMIT_SHA=dev
ARG BUILT_AT=
# IN_CONTAINER lets the server listen on every interface of the container; Compose publishes the port on 127.0.0.1.
ENV COMMIT_SHA=$COMMIT_SHA BUILT_AT=$BUILT_AT IN_CONTAINER=true HOST=0.0.0.0 PORT=3002
COPY --from=build /out/moneyrill-server /moneyrill-server
USER nonroot
EXPOSE 3002
HEALTHCHECK --interval=10s --retries=10 CMD ["/moneyrill-server", "healthcheck"]
ENTRYPOINT ["/moneyrill-server"]
