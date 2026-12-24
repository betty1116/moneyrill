# The Moneyrill server (src/server/) as a container image: the API, the web UI and the migrations in one static binary.

# The web UI (Node is needed only here).
FROM --platform=$BUILDPLATFORM node:22-bookworm-slim AS ui
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
RUN npm run build

# The server, with the UI and the migrations embedded; its tests run here (the ones that need a database skip).
# Built and tested on this machine's own processor, then compiled for the target one: emulating it is many times slower.
FROM --platform=$BUILDPLATFORM golang:1.27-bookworm AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY *.go ./
COPY src/server ./src/server
COPY --from=ui /app/dist ./dist
RUN go vet ./src/server/... . && go test ./src/server/... .
ARG TARGETOS TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -tags embedui -trimpath -ldflags "-s -w" -o /moneyrill-server ./src/server/cmd/moneyrill-server
RUN mkdir /data

# Runtime: the binary alone, on distroless (CA certificates and time zones, no shell), as user 1000 (the token
# key file must be readable by it).
FROM gcr.io/distroless/static-debian12
COPY --from=build /moneyrill-server /moneyrill-server
# The database (one SQLite file) lives here, on a volume. Docker gives a new volume the owner this folder has.
COPY --from=build --chown=1000:1000 --chmod=0700 /data /data
ARG COMMIT_SHA=dev
ARG BUILT_AT=
ENV COMMIT_SHA=$COMMIT_SHA BUILT_AT=$BUILT_AT IN_CONTAINER=true HOST=0.0.0.0 PORT=3002
# The scripts read these. Images from before the Go server have neither; storage=sqlite is one that keeps its data in /data.
LABEL org.moneyrill.server=go org.moneyrill.storage=sqlite
USER 1000:1000
EXPOSE 3002
ENTRYPOINT ["/moneyrill-server"]
