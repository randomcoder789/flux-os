# Flux live USB: start the X11 installer desktop on the first virtual terminal.
if [ -z "${DISPLAY:-}" ] && [ "$(tty 2>/dev/null || true)" = "/dev/tty1" ]; then
  if [ -x /etc/flux/live/xinitrc ]; then
    exec startx /etc/flux/live/xinitrc
  fi
fi
