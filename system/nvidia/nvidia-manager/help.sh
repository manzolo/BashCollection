# nvidia-manager module: usage text
# Sourced by nvidia-manager.sh — do not execute directly.

show_help() {
    cat <<EOF
Usage: $SCRIPT_NAME [OPTIONS]
       $SCRIPT_NAME COMMAND [ARGUMENT]

Interactive NVIDIA driver and GPU management tool. Without a command it opens
the menu; a command does one thing without dialogs and exits (0 done, not 0 failed).

Options:
  -h, --help      Show this help message and exit

Commands:
  list-drivers              Driver packages apt offers; marks the installed and
                            the recommended one
  install-driver [VERSION]  Install a driver: 580, nvidia-driver-580, nvidia-driver
                            (Debian), or nothing for the recommended one
                            (ubuntu-drivers, else the newest)
  remove-drivers [--yes]    Remove every NVIDIA driver package; asks unless --yes
  install-toolkit           Install NVIDIA Container Toolkit and configure Docker
                            or containerd
  remove-toolkit            Remove the toolkit, its repository and its key

Features:
  - Check NVIDIA driver status with nvidia-smi
  - Live GPU dashboard with utilization, temperature, VRAM, power, fan and processes
  - Install, update and clean NVIDIA drivers
  - Configure performance settings: persistence mode, power limit, fan speed, clock offsets
  - View GPU processes and terminate selected PIDs
  - Install and validate NVIDIA Container Toolkit
  - Run troubleshooting diagnostics

Run:
  sudo $SCRIPT_NAME
EOF
}

