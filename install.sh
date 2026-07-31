#!/bin/bash
# install.sh — put the tools on the machine that drives the projector.
#
#   ./install.sh                      tools only
#   ./install.sh --xorg               + the frame-packing modelines
#   ./install.sh --service [ROOT]     + theater on boot, serving ROOT
#   ./install.sh --xorg --service ~/Videos
#
# Nothing here touches the MVC decoder; that is mvc-decoder/build.sh.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PREFIX=${PREFIX:-/usr/local}
DO_XORG=0 DO_SVC=0 SVC_ROOT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --xorg)    DO_XORG=1 ;;
    --service) DO_SVC=1; [[ "${2:-}" == /* || "${2:-}" == ~* ]] && { SVC_ROOT="$2"; shift; } ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "unknown flag $1" >&2; exit 1 ;;
  esac
  shift
done

MISSING=""
for c in ffmpeg ffprobe mpv python3; do command -v "$c" >/dev/null || MISSING="$MISSING $c"; done
if [ -n "$MISSING" ]; then
  echo "missing:$MISSING" >&2
  echo "  sudo apt install ffmpeg mpv python3" >&2
  exit 1
fi
# xinit is only needed for the headless launch path, so warn rather than fail.
command -v xinit >/dev/null || echo "note: xinit not found — needed to start X on a headless box (sudo apt install xinit)" >&2

sudo install -m755 "$HERE"/tools/play3d "$HERE"/tools/mvc3d "$HERE"/tools/theater "$PREFIX/bin/"
echo "installed play3d, mvc3d, theater -> $PREFIX/bin"

if [ "$DO_XORG" = 1 ]; then
  # The modelines are additive; keep whatever was there before.
  if [ -f /etc/X11/xorg.conf ] && ! grep -q '1920x2205' /etc/X11/xorg.conf; then
    sudo cp /etc/X11/xorg.conf /etc/X11/xorg.conf.bak-pre3d
    echo "backed up existing xorg.conf -> /etc/X11/xorg.conf.bak-pre3d"
  fi
  if grep -q '1920x2205' /etc/X11/xorg.conf 2>/dev/null; then
    echo "xorg.conf already has the frame-packing modelines, leaving it alone"
  else
    sudo install -m644 "$HERE/xorg/xorg.conf.frame-packing" /etc/X11/xorg.conf
    echo "installed frame-packing modelines -> /etc/X11/xorg.conf"
  fi
fi

if [ "$DO_SVC" = 1 ]; then
  # Run as the invoking user, not root — under sudo, $HOME is /root, so take
  # the home directory from passwd instead.
  SVC_USER=${SUDO_USER:-$USER}
  SVC_HOME=$(getent passwd "$SVC_USER" | cut -d: -f6)
  SVC_ROOT=${SVC_ROOT:-$SVC_HOME/Videos}
  SVC_ROOT="${SVC_ROOT/#\~/$SVC_HOME}"          # survives a quoted ~/Videos
  sudo -u "$SVC_USER" mkdir -p "$SVC_ROOT" 2>/dev/null
  printf 'THEATER_ROOT=%s\nTHEATER_PORT=8380\n' "$SVC_ROOT" | sudo tee /etc/default/theater >/dev/null
  sudo sed "s/@USER@/$SVC_USER/" "$HERE/systemd/theater.service" |
    sudo tee /etc/systemd/system/theater.service >/dev/null
  sudo systemctl daemon-reload
  sudo systemctl enable --now theater.service
  echo "theater running as $SVC_USER, serving $SVC_ROOT — edit /etc/default/theater to change"
  # X from a service needs permission to touch the console; without this the
  # unit starts fine and then fails the moment you press play.
  if [ ! -f /etc/X11/Xwrapper.config ] || ! grep -q 'allowed_users=anybody' /etc/X11/Xwrapper.config; then
    echo
    echo "NOTE: to let theater start X on a headless box, you also need:"
    echo "  echo 'allowed_users=anybody' | sudo tee -a /etc/X11/Xwrapper.config"
    echo "  sudo usermod -aG tty,video $SVC_USER"
  fi
fi

echo
IP=$(tailscale ip -4 2>/dev/null | head -1)
echo "done. play a file with:   play3d --out fp /path/to/movie.mkv"
[ "$DO_SVC" = 1 ] && echo "remote control at:       http://${IP:-<this-host>}:8380"
exit 0
