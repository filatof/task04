FROM golang:1.26.0-alpine3.23 AS builder

RUN apk add --no-cache make
ENV CGO_ENABLED=0
WORKDIR /go/src/app
COPY go.mod go.sum ./
RUN go mod download
RUN go mod verify
COPY . /go/src/app
ARG COMMIT
ARG VERSION
RUN test -n "$COMMIT" || (echo "COMMIT argument is required" && exit 1)
RUN test -n "$VERSION" || (echo "VERSION argument is required" && exit 1)
RUN make miniflux COMMIT=$COMMIT VERSION=$VERSION

FROM docker.io/library/alpine:3.23

LABEL org.opencontainers.image.title=Miniflux
LABEL org.opencontainers.image.description="Miniflux is a minimalist and opinionated feed reader"
LABEL org.opencontainers.image.vendor="Frédéric Guillot"
LABEL org.opencontainers.image.licenses=Apache-2.0
LABEL org.opencontainers.image.url=https://miniflux.app
LABEL org.opencontainers.image.source=https://github.com/miniflux/v2
LABEL org.opencontainers.image.documentation=https://miniflux.app/docs/
EXPOSE 8080
ENV LISTEN_ADDR=0.0.0.0:8080
RUN apk --no-cache add ca-certificates tzdata
COPY --from=builder /go/src/app/miniflux /usr/bin/miniflux
ARG COMMIT
LABEL org.opencontainers.image.revision=$COMMIT
USER 65534
ENTRYPOINT ["/usr/bin/miniflux"]