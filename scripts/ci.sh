#!/usr/bin/env bash
set -euo pipefail

mode=all
case "${1:-}" in
  --build|--test-wheel) mode=${1#--}; shift ;;
esac
if (( $# > 2 )) || [[ "$mode" != all && ( $# != 2 || -z "${2:-}" ) ]]; then
  printf 'Usage: %s [python-version] [new-artifact-directory]\n' "$0" >&2
  printf '       %s --build python-version new-artifact-directory\n' "$0" >&2
  printf '       %s --test-wheel python-version existing-artifact-directory\n' "$0" >&2
  exit 2
fi

python_version=${1:-3.11}
output_directory=
if [[ "$mode" == test-wheel ]]; then
  distribution_directory=$(cd -- "$2" && pwd)
elif [[ -n "${2:-}" ]]; then
  output_directory=$2
  if [[ "$output_directory" != /* ]]; then
    output_directory="$PWD/$output_directory"
  fi
  if [[ -e "$output_directory" || -L "$output_directory" ]]; then
    printf 'Artifact directory must not already exist: %s\n' "$output_directory" >&2
    exit 2
  fi
fi

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work_directory=$(mktemp -d "${TMPDIR:-/tmp}/fastapi-cordis-ci.XXXXXX")
trap 'rm -rf "$work_directory"' EXIT
printf 'Fresh validation workspace: %s\n' "$work_directory"

export UV_PROJECT_ENVIRONMENT="$work_directory/dev"
export UV_CACHE_DIR="$work_directory/uv-cache"
export RUFF_CACHE_DIR="$work_directory/ruff-cache"
export PYTHONDONTWRITEBYTECODE=1
unset PYTHONPATH PYTHONHOME
cd "$repo_root"

uv sync --locked --no-install-project --python "$python_version" --group dev
dev_python="$UV_PROJECT_ENVIRONMENT/bin/python"
"$dev_python" --version
version=$("$dev_python" -c 'import tomllib; print(tomllib.load(open("pyproject.toml", "rb"))["project"]["version"])')

check_install() {
  local artifact=$1 installation=$2
  uv venv --python "$dev_python" "$installation"
  uv pip install --python "$installation/bin/python" "$artifact"
  uv pip check --python "$installation/bin/python"
  (
    cd "$work_directory"
    "$installation/bin/python" -I "$repo_root/scripts/smoke_install.py" "$version"
  )
}

if [[ "$mode" != test-wheel ]]; then
  distribution_directory="$work_directory/dist"
  "$UV_PROJECT_ENVIRONMENT/bin/ruff" check src tests examples scripts
  "$UV_PROJECT_ENVIRONMENT/bin/ruff" format --check src tests examples scripts
  # uv builds the wheel from the freshly built source distribution.
  uv build --no-sources --python "$dev_python" --out-dir "$distribution_directory"
  uv tool run --isolated --python "$dev_python" --from twine==7.0.0 \
    twine check --strict "$distribution_directory/"*
  "$dev_python" scripts/check_artifacts.py "$distribution_directory"
  check_install "$distribution_directory/fastapi_cordis-$version.tar.gz" "$work_directory/sdist"
fi

if [[ "$mode" != build ]]; then
  wheel="$distribution_directory/fastapi_cordis-$version-py3-none-any.whl"
  uv pip install --python "$dev_python" --no-deps "$wheel"
  "$dev_python" -I -m pytest -q -o "cache_dir=$work_directory/pytest-cache"
  check_install "$wheel" "$work_directory/wheel"
fi

if [[ -n "$output_directory" ]]; then
  mkdir "$output_directory"
  cp "$distribution_directory/"*.whl "$distribution_directory/"*.tar.gz "$output_directory/"
  printf 'Validated distributions: %s\n' "$output_directory"
fi
printf 'Validation passed for Python %s\n' "$python_version"
