# Flux: the OpenRouter key is kept in the system keyring (see flux ai setup).
# No API key is exported by login shells.
# Freebuff and other per-user CLI tools install under ~/.local/bin.
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) PATH="$HOME/.local/bin:$PATH"; export PATH ;;
esac
