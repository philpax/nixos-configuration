{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.ai.comfyui;

  image = "comfyui-custom:latest";
  baseImage = "pytorch/pytorch:2.10.0-cuda13.0-cudnn9-devel";
  # What ComfyUI listens on in the container, and where it is published unless `--port` says
  # otherwise.
  containerPort = 8188;

  rebuild = pkgs.writeShellApplication {
    name = "comfyui-rebuild";
    runtimeInputs = [
      pkgs.git
      pkgs.podman
    ];
    text = ''
      set -e

      COMFYUI_DIR="${cfg.directory}"

      echo "Building/updating ComfyUI Podman image..."

      if [ ! -d "$COMFYUI_DIR/.git" ]; then
        echo "Cloning ComfyUI repository..."
        TMPDIR=$(mktemp -d)
        ${pkgs.git}/bin/git clone https://github.com/comfyanonymous/ComfyUI.git "$TMPDIR/ComfyUI"
        # Move git content into existing directory (preserving files like models/)
        cp -rn "$TMPDIR/ComfyUI/." "$COMFYUI_DIR/"
        mv "$TMPDIR/ComfyUI/.git" "$COMFYUI_DIR/.git"
        rm -rf "$TMPDIR"
      fi

      cd "$COMFYUI_DIR"

      ${pkgs.git}/bin/git config --global --add safe.directory "$COMFYUI_DIR"

      ${pkgs.git}/bin/git fetch origin
      ${pkgs.git}/bin/git pull origin master

      if podman image exists ${image}; then
        echo "Removing old ComfyUI image..."
        podman rmi ${image}
      fi

      cat << EOF > /tmp/Dockerfile
      FROM ${baseImage}

      RUN apt-get update && apt-get install -y git libgl1 libglib2.0-0

      WORKDIR /workspace

      COPY requirements.txt .

      RUN pip install --break-system-packages -r requirements.txt

      ENTRYPOINT ["python", "main.py", "--listen", "--enable-cors-header"]
      EOF

      podman build -t ${image} -f /tmp/Dockerfile .

      rm /tmp/Dockerfile

      echo "ComfyUI Podman image rebuilt successfully!"
    '';
  };

  start = pkgs.writeShellApplication {
    name = "comfyui-start";
    runtimeInputs = [ pkgs.podman ];
    text = ''
      set -e

      COMFYUI_DIR="${cfg.directory}"
      cd "$COMFYUI_DIR"

      if ! podman image exists ${image}; then
        echo "Error: ComfyUI Podman image not found. Please run 'comfyui-rebuild' first."
        exit 1
      fi

      # Default to the nix-configured port; let callers override with
      # `--port N`.
      FOREGROUND=false
      PORT=${toString containerPort}
      while [ $# -gt 0 ]; do
        case "$1" in
          --foreground) FOREGROUND=true ;;
          --port)
            shift
            if [ $# -eq 0 ]; then
              echo "Error: --port requires a value" >&2
              exit 2
            fi
            PORT="$1"
            ;;
          --port=*) PORT="''${1#--port=}" ;;
          *)
            echo "Error: unknown argument '$1'" >&2
            exit 2
            ;;
        esac
        shift
      done

      # Ananke sets CUDA_VISIBLE_DEVICES on us with the GPU id(s) it picked.
      # CDI's `nvidia.com/gpu=N` accepts a comma-separated index list, so we
      # forward it directly: the container only sees the picked GPU(s) and
      # Comfy's `cuda:0` actually maps to it. Falls back to `all` when the
      # script is invoked outside ananke.
      GPU_DEVICES="''${CUDA_VISIBLE_DEVICES:-all}"

      if [ "$FOREGROUND" = true ]; then
        echo "Starting ComfyUI in foreground on port $PORT (GPUs: $GPU_DEVICES)..."
        exec podman run --rm --name comfyui \
          --device "nvidia.com/gpu=$GPU_DEVICES" \
          -v "$COMFYUI_DIR:/workspace:U" \
          -p "127.0.0.1:$PORT:${toString containerPort}" \
          ${image}
      else
        echo "Starting ComfyUI (detached) on port $PORT (GPUs: $GPU_DEVICES)..."
        podman run -d --rm --name comfyui \
          --device "nvidia.com/gpu=$GPU_DEVICES" \
          -v "$COMFYUI_DIR:/workspace:U" \
          -p "127.0.0.1:$PORT:${toString containerPort}" \
          ${image}
        echo "ComfyUI started. Access at http://localhost:$PORT"
      fi
    '';
  };

  stop = pkgs.writeShellApplication {
    name = "comfyui-stop";
    runtimeInputs = [ pkgs.podman ];
    text = ''
      podman kill comfyui
      echo "ComfyUI stopped."
    '';
  };
in
{
  options.ai.comfyui = {
    directory = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "ComfyUI checkout to run, which comfyui-rebuild creates; null leaves ComfyUI out.";
    };
    start = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = start;
      description = "The comfyui-start command, for Ananke to run.";
    };
    stop = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      default = stop;
      description = "The comfyui-stop command, for Ananke to run.";
    };
  };

  config.environment.systemPackages = lib.mkIf (cfg.directory != null) [
    rebuild
    start
    stop
  ];
}
