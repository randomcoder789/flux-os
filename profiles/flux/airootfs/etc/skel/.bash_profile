# Flux live USB: start the X11 installer desktop on the first virtual terminal.
if [ -z "${DISPLAY:-}" ] && [ "$(tty 2>/dev/null || true)" = "/dev/tty1" ]; then
  if [ -x /etc/flux/live/xinitrc ]; then
    # CI test boot (flux.installer_test=1): keep the X output in a file and
    # send it to the serial console when the X session ends, so the QEMU test
    # can tell a stopped X server from a slow install.
    if tr ' ' '\n' < /proc/cmdline 2>/dev/null | grep -qx 'flux.installer_test=1'; then
      startx /etc/flux/live/xinitrc >/tmp/flux-startx.log 2>&1
      sudo -n sh -c 'printf "FLUX_INSTALL_TEST: X session ended\n" > /dev/ttyS0; tail -n 25 /tmp/flux-startx.log > /dev/ttyS0 2>&1; tail -n 25 /home/flux/.local/share/xorg/Xorg.0.log > /dev/ttyS0 2>&1' 2>/dev/null || true
    else
      exec startx /etc/flux/live/xinitrc
    fi
  fi
fi
