#!/bin/sh
# Managed by Ansible (workstation). The desktop of an RDP session: Xfce, with the environment a
# display manager would set (apps need XDG_CURRENT_DESKTOP to find the keyring).
if [ -r /etc/profile ]; then . /etc/profile; fi
if [ -r ~/.profile ]; then . ~/.profile; fi
export DESKTOP_SESSION=xubuntu XDG_SESSION_DESKTOP=xubuntu XDG_CURRENT_DESKTOP=XFCE
export XDG_SESSION_TYPE=x11
xset s off # never blank, agents would see a black screen
exec /etc/X11/Xsession startxfce4
