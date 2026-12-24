# Basalt (https://github.com/jesdga95/basalt) ships a Dockerfile, but this one
# is kept: it drops the runtime image's CUDA forward-compatibility libraries,
# which make every CUDA call fail on GeForce cards, and its entrypoint takes
# the argv Ananke supplies (`serve ...`). The engine builds for sm_120 only;
# the build makes the server's .venv with uv from pyproject.toml/uv.lock.

ARG CUDA_TAG=13.4.3

FROM docker.io/nvidia/cuda:${CUDA_TAG}-devel-ubuntu24.04 AS build
ARG DEBIAN_FRONTEND=noninteractive
ARG BASALT_MODELS="qwen4exp;inkling2"
RUN apt-get update \
    && apt-get install --yes --no-install-recommends cmake ninja-build g++ git python3 ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/basalt
COPY . .
# The python_env target runs `uv sync` into .venv; pin it to the system Python
# so the venv works in the runtime stage and no uv Python is downloaded.
RUN cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
      "-DBASALT_MODELS=${BASALT_MODELS}" \
    && UV_PYTHON=/usr/bin/python3 UV_PYTHON_PREFERENCE=only-system UV_PYTHON_DOWNLOADS=never \
       cmake --build build -j"$(nproc)" \
    && rm -rf build

FROM docker.io/nvidia/cuda:${CUDA_TAG}-runtime-ubuntu24.04
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
         ca-certificates libavcodec60 libavformat60 libavutil58 libswscale7 python3 \
    && rm -rf /var/lib/apt/lists/*
# The runtime image's forward-compatibility libraries only work on datacenter
# GPUs; on a GeForce card every CUDA call fails with them present.
RUN rm -rf /usr/local/cuda-13.4/compat /usr/local/cuda-13/compat /usr/local/cuda/compat
WORKDIR /opt/basalt
COPY --from=build /opt/basalt/.venv            /opt/basalt/.venv
COPY --from=build /opt/basalt/bin              /opt/basalt/bin
COPY --from=build /opt/basalt/serve            /opt/basalt/serve
COPY --from=build /opt/basalt/tools            /opt/basalt/tools
COPY --from=build /opt/basalt/data             /opt/basalt/data
COPY --from=build /opt/basalt/basalt-entry.py  /opt/basalt/basalt-entry.py
COPY --from=build /opt/basalt/pyproject.toml \
                  /opt/basalt/uv.lock \
                  /opt/basalt/
COPY --from=build /opt/basalt/LICENSE \
                  /opt/basalt/THIRD_PARTY_LICENSES \
                  /opt/basalt/
# The container runs as root under rootless Podman (host user outside it), as
# the old image did; /data is the server's HOME and writable cache directory.
RUN mkdir -p /data /models
ENV HOME=/data \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH=/opt/basalt/bin:$PATH
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/bin/python3", "/opt/basalt/basalt-entry.py"]
CMD ["--help"]
