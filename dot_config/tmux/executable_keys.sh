#!/usr/bin/env zsh
# Key cheat sheet for the C-a ? popup. Generated from shortcuts/tmux.toml: run `sheets generate`.
# Colors match the hint row in portable.conf.
b=$'\e[1;34m' g=$'\e[1;32m' y=$'\e[1;33m' m=$'\e[1;35m' d=$'\e[2m' r=$'\e[0m'

print -rn -- "
  ${d}Press C-a, then the key.${r}

  ${b}Tabs${r}                           ${g}Splits${r}
  ${b}c       ${r}New tab                ${g}|       ${r}Split side by side
  ${b}1-9     ${r}Go to tab              ${g}-       ${r}Split top and bottom
  ${b}n p     ${r}Next / previous tab    ${g}h j k l ${r}Move to a split
  ${b},       ${r}Rename tab             ${g}z       ${r}Zoom in or out
  ${b}&       ${r}Close tab              ${g}x       ${r}Close split
  ${b}w       ${r}Pick from a list       ${g}q       ${r}Show numbers

  ${y}Scroll and copy${r}                ${m}Session${r}
  ${y}[       ${r}Scroll mode (q exits)  ${m}d       ${r}Detach
  ${y}v y     ${r}Select / copy          ${m}s       ${r}Pick a session
  ${y}]       ${r}Paste                  ${m}\$       ${r}Rename session
  ${y}drag    ${r}Copy with the mouse    ${m}C-s     ${r}Save now
                                 ${m}C-r     ${r}Restore saved

  Other
  ?       Show the keys          r       Reload config
  H       Show or hide hint row  :       Type a command
  m       Mouse on or off        C-a     Reach an inner tmux

  ${d}Every key: C-a : list-keys. Any key closes this.${r}"
read -sk1
