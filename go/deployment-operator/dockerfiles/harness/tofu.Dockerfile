ARG OPENTOFU_IMAGE_TAG=1.13.11
ARG OPENTOFU_IMAGE=ghcr.io/opentofu/opentofu:${OPENTOFU_IMAGE_TAG}-minimal

ARG HARNESS_BASE_IMAGE_TAG=latest
ARG HARNESS_BASE_IMAGE_REPO=harness-base
ARG HARNESS_BASE_IMAGE=$HARNESS_BASE_IMAGE_REPO:$HARNESS_BASE_IMAGE_TAG

FROM $OPENTOFU_IMAGE AS opentofu
FROM $HARNESS_BASE_IMAGE AS final
ARG OPENTOFU_IMAGE_TAG

COPY --from=opentofu /usr/local/bin/tofu /bin/tofu
ADD --chmod=0644 --checksum=sha256:142b957651baf401646dd7f3d855cb7c4f6f0921d645faa27e7cb540bc33cf4c \
    https://raw.githubusercontent.com/opentofu/opentofu/v${OPENTOFU_IMAGE_TAG}/LICENSE /LICENSE.opentofu

LABEL sh.plural.harness/opentofu-license="MPL-2.0" \
      sh.plural.harness/opentofu-source="https://github.com/opentofu/opentofu/tree/v${OPENTOFU_IMAGE_TAG}"
