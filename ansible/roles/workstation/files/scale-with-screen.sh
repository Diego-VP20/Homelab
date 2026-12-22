#!/bin/bash
# Managed by Ansible (workstation). Text at 150% on a screen about as wide as 4K, else 100%.
# Runs in the session, reacts whenever the RDP window changes size.
scale() {
  local width dpi=96
  width=$(xrandr | sed -n 's/.*current \([0-9]*\) x.*/\1/p')
  [ "${width:-0}" -ge 3000 ] && dpi=144
  xfconf-query -c xsettings -p /Xft/DPI -n -t int -s "$dpi"
}
scale
xev -root -event randr | grep --line-buffered RRScreenChangeNotify | while read -r _; do scale; done
