FROM golang:1.25-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
COPY internal ./internal
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/server ./cmd/server

FROM alpine:3.21
RUN apk add --no-cache ca-certificates tzdata
# Medication slots and "today" are computed in the server's local time zone.
ENV TZ=Asia/Jakarta GIN_MODE=release
WORKDIR /app
COPY --from=build /out/server ./server
COPY migrations ./migrations
USER nobody
CMD ["./server"]
