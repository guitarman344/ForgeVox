#!/bin/bash
# Crea (o aggiorna) l'ambiente Python riservato a ForgeVox, indipendente da ComfyUI e da altre app.
# Serve uv (brew install uv). Uso: scripts/crea-ambiente-python.sh
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
env="$HOME/Library/Application Support/ForgeVox/python"
[ -x "$env/bin/python" ] || uv venv --python 3.12 "$env"
uv pip install --python "$env/bin/python" -r "$root/Support/python/requirements.txt"
"$env/bin/python" -c "import torch, scipy, transformers; from torchaudio.models import hdemucs_high; print('Ambiente pronto: PyTorch', torch.__version__)"
