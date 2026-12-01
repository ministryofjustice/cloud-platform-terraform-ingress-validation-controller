# Build stage: compile the patched controller binary from ingress-nginx source.
# Upstream kubernetes/ingress-nginx is archived, so the source is Chainguard's maintained fork,
# at the same tag and commit Chainguard builds the ingress-nginx-controller image from.
ARG INGRESS_NGINX_IMAGE=cgr.dev/justice.gov.uk/ingress-nginx-controller:1.15.16@sha256:fd4f9d94b5ec5297dbeba6e915b0e50e779d4fe816bfe8d95a36dc63d5504739
FROM --platform=$BUILDPLATFORM golang:1.26.11-alpine@sha256:ecb67f987aa1a57794c91d19ade7ae0209f2f0f5496aaef9e6ae85ddf92d02ab AS builder

RUN apk add --no-cache git gcc musl-dev

WORKDIR /src

# Clone the exact ingress-nginx version, check the commit and apply the patch
ARG INGRESS_NGINX_REPO=https://github.com/chainguard-forks/ingress-nginx.git
ARG INGRESS_NGINX_VERSION=controller-v1.15.16
ARG INGRESS_NGINX_COMMIT=29e7c87140a9d88ffd3cf26ff07852bb81dc0a4a
RUN git clone --depth 1 --branch ${INGRESS_NGINX_VERSION} ${INGRESS_NGINX_REPO} . \
 && test "$(git rev-parse HEAD)" = "${INGRESS_NGINX_COMMIT}"

# Apply the patch to re-enable nginx -t in admission webhook
COPY patch/re-enable-nginx-test.patch /tmp/
RUN git apply /tmp/re-enable-nginx-test.patch

# Download dependencies and build
RUN go mod download
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build \
    -trimpath \
    -ldflags "-s -w \
      -X k8s.io/ingress-nginx/version.RELEASE=${INGRESS_NGINX_VERSION}-validator \
      -X k8s.io/ingress-nginx/version.COMMIT=$(git rev-parse --short HEAD) \
      -X k8s.io/ingress-nginx/version.REPO=${INGRESS_NGINX_REPO}" \
    -o /nginx-ingress-controller \
    k8s.io/ingress-nginx/cmd/nginx

# Final stage: overlay patched binary onto the Chainguard controller image.
# /nginx-ingress-controller is a symlink to /usr/bin/nginx-ingress-controller in this image.
ARG INGRESS_NGINX_IMAGE
FROM ${INGRESS_NGINX_IMAGE}

USER root
COPY --from=builder /nginx-ingress-controller /usr/bin/nginx-ingress-controller
USER www-data
