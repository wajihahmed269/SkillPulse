# Stage 1: Build
FROM golang:1.26-alpine AS builder

WORKDIR /app

COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o skillpulse .

# Stage 2: Run
FROM alpine:3.23

LABEL org.opencontainers.image.title="SkillPulse Backend" \
      org.opencontainers.image.description="Go API for the SkillPulse learning tracker" \
      org.opencontainers.image.source="https://github.com/LondheShubham153/github-actions-kubernetes-masterclass"

RUN apk --no-cache add ca-certificates \
    && addgroup -S skillpulse \
    && adduser -S -G skillpulse skillpulse

WORKDIR /app

COPY --from=builder --chown=skillpulse:skillpulse /app/skillpulse .

USER skillpulse

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/health >/dev/null || exit 1

CMD ["./skillpulse"]
