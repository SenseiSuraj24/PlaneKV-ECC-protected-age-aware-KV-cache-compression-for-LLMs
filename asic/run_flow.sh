#!/bin/bash
# usage: ORFS_DIR=/path/to/OpenROAD-flow-scripts asic/run_flow.sh [make target]   (default: finish)
# openroad, yosys and klayout are taken from PATH.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
: "${ORFS_DIR:?set ORFS_DIR to your OpenROAD-flow-scripts checkout}"
export OPENROAD_EXE=${OPENROAD_EXE:-$(command -v openroad)}
export YOSYS_EXE=${YOSYS_EXE:-$(command -v yosys)} YOSYS_CMD=${YOSYS_CMD:-$(command -v yosys)}
export KLAYOUT_CMD=${KLAYOUT_CMD:-$(command -v klayout)}
cd "$ORFS_DIR/flow"
make DESIGN_CONFIG="$ROOT/asic/config.mk" WORK_HOME="$ROOT/asic/work" "${1:-finish}"
