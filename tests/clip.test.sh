#!/bin/bash
# clip sends plain text or HTML to the right clipboard tool on each platform, with stubs
# for the tools (they save what they get), and falls back to OSC 52 with no desktop.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CLIP="$ROOT/dot_local/bin/executable_clip"
T="$(mktemp -d /tmp/clip.XXXXXX)"; trap 'rm -rf "$T"' EXIT
FAIL=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }

mkdir -p "$T/bin" "$T/out"
# Each stub saves its arguments and stdin under out/<name>.
for c in pbcopy wl-copy xclip; do
  printf '#!/bin/sh\necho "$*" > "%s/out/%s.args"\ncat > "%s/out/%s.in"\n' "$T" "$c" "$T" "$c" > "$T/bin/$c"
done
# osascript: argv after "-" are the HTML and plain-text files; stdin is the JXA program.
printf '#!/bin/sh\nshift 3\ncp "$1" "%s/out/osascript.html"; cp "$2" "%s/out/osascript.in"\ncat >/dev/null\n' "$T" "$T" > "$T/bin/osascript"
# powershell.exe: saves its arguments and the files WSLENV names (passed as paths with /p).
cat > "$T/bin/powershell.exe" <<S
#!/bin/sh
echo "\$*" > "$T/out/powershell.args"
echo "\$WSLENV" > "$T/out/powershell.wslenv"
cp "\$CLIP_TEXT" "$T/out/powershell.in"
[ -z "\$CLIP_HTML" ] || cp "\$CLIP_HTML" "$T/out/powershell.html"
S
printf '#!/bin/sh\necho "<p>rendered by pandoc</p>"\necho "<table>"\necho "<tr><td>x</td></tr>"\necho "</table>"\n' > "$T/bin/pandoc"
chmod +x "$T/bin/"*

run() { # run <backend> <clip args...>, with stdin passed through
  local b="$1"; shift
  rm -f "$T/out/"*
  env -u SSH_CONNECTION -u SSH_TTY -u WSLENV PATH="$T/bin:/usr/bin:/bin" CLIP_BACKEND="$b" CLIP_TTY="${CLIP_TTY:-$T/tty}" "$BASH" "$CLIP" "$@"
}
same() { # name, file, want
  if [ -f "$2" ] && [ "$(cat "$2")" = "$3" ]; then ok "$1"; else bad "$1: got '$(cat "$2" 2>/dev/null)'"; fi
}

text='héllo — ünïcode ✓'
printf '%s' "$text" | run macos;   same "macos plain" "$T/out/pbcopy.in" "$text"
printf '%s' "$text" | run wayland; same "wayland plain" "$T/out/wl-copy.in" "$text"
printf '%s' "$text" | run x11;     same "x11 plain" "$T/out/xclip.in" "$text"
grep -q -- '-selection clipboard' "$T/out/xclip.args" && ok "x11 uses the clipboard selection" || bad "x11 selection"
printf '%s' "$text" | run wsl;     same "wsl plain" "$T/out/powershell.in" "$text"
[ -f "$T/out/powershell.html" ] && bad "wsl plain sent HTML" || ok "wsl plain is text only"
grep -qx 'CLIP_TEXT/p' "$T/out/powershell.wslenv" && ok "wsl passes the path through WSLENV" || bad "wslenv: $(cat "$T/out/powershell.wslenv")"

printf '%s' "$text" > "$T/note.txt"
run wayland "$T/note.txt"; same "file argument" "$T/out/wl-copy.in" "$text"

printf '# Title\n\n| a |\n|---|\n| 1 |\n' > "$T/note.md"
run wsl --rich "$T/note.md"
same "wsl rich keeps the plain text" "$T/out/powershell.in" "$(cat "$T/note.md")"
grep -qx 'CLIP_TEXT/p:CLIP_HTML/p' "$T/out/powershell.wslenv" && ok "wsl rich passes both paths through WSLENV" || bad "rich wslenv: $(cat "$T/out/powershell.wslenv")"
grep -q 'rendered by pandoc' "$T/out/powershell.html" && ok "Markdown rendered with pandoc" || bad "no pandoc render"
grep -q '<table style="border-collapse:collapse">' "$T/out/powershell.html" && ok "tables get borders" || bad "table style"
grep -q '<td style="border:1px solid #ccc;padding:4px 8px">' "$T/out/powershell.html" && ok "cells get borders" || bad "cell style"
printf '<table>\n<tr>\n<th style="text-align: right;">n</th>\n<td>v</td>\n</tr>\n</table>\n' > "$T/aligned.html"
run wayland --rich "$T/aligned.html"
grep -q '<th style="border:1px solid #ccc;padding:4px 8px;text-align: right;">' "$T/out/wl-copy.in" && ok "aligned cells keep their alignment" || bad "aligned cell: $(grep '<th' "$T/out/wl-copy.in")"
[ "$(grep -o 'style=' "$T/out/wl-copy.in" | wc -l | tr -d ' ')" = 4 ] && ok "no cell gets two style attributes" || bad "duplicate styles"

printf '<p>already html</p>\n' > "$T/page.html"
run wayland --rich "$T/page.html"
grep -q 'already html' "$T/out/wl-copy.in" && ! grep -q pandoc "$T/out/wl-copy.in" && ok "HTML file isn't rendered as Markdown" || bad "HTML file"
grep -q 'text/html' "$T/out/wl-copy.args" && ok "wayland rich is text/html" || bad "wayland type"
printf '<table class="x"><tr><th style="text-align:right">a</th><td>b</td><td align="right" style="color:red">c</td></tr></table>' | run wayland --rich
grep -q '<table style="border-collapse:collapse" class="x">' "$T/out/wl-copy.in" && ok "a table with attributes gets borders" || bad "table attrs: $(cat "$T/out/wl-copy.in")"
grep -q '<td style="border:1px solid #ccc;padding:4px 8px">b</td>' "$T/out/wl-copy.in" && ok "cells on a shared line all get borders" || bad "shared line"
grep -q '<td align="right" style="border:1px solid #ccc;padding:4px 8px;color:red">' "$T/out/wl-copy.in" && ok "a style after other attributes is merged" || bad "style not first"
[ "$(grep -o 'style=' "$T/out/wl-copy.in" | wc -l | tr -d ' ')" = 5 ] && ok "no tag gets two style attributes (one line)" || bad "duplicate styles on one line"
printf '  \n<i>lead</i>' | run wayland --rich
grep -q '<i>lead</i>' "$T/out/wl-copy.in" && ! grep -q pandoc "$T/out/wl-copy.in" && ok "HTML after leading whitespace is detected" || bad "leading whitespace"
printf '<b>piped</b>' | run x11 --rich
grep -q '<b>piped</b>' "$T/out/xclip.in" && grep -q 'text/html' "$T/out/xclip.args" && ok "piped HTML detected" || bad "piped HTML"

run macos --rich "$T/note.md"
grep -q 'rendered by pandoc' "$T/out/osascript.html" && ok "macos rich sets HTML" || bad "macos HTML"
same "macos rich keeps plain text too" "$T/out/osascript.in" "$(cat "$T/note.md")"

printf '%s' "$text" | CLIP_TTY="$T/tty" run osc52 --rich 2>"$T/err"; out="$(cat "$T/tty")"
grep -q 'plain text' "$T/err" && ok "osc52 says rich isn't possible" || bad "osc52 warning"
want="$(printf '\033]52;c;%s\a' "$(printf '%s' "$text" | base64 | tr -d '\n')")"
[ "$out" = "$want" ] && ok "osc52 sequence" || bad "osc52 sequence: $(printf '%s' "$out" | od -c | head -2)"

# Without pandoc, npx runs pinned from its own project under the cache, never under $TMPDIR.
mkdir -p "$T/nopandoc" "$T/tmpdir/node_modules/.bin"
cp "$T/bin/wl-copy" "$T/nopandoc/wl-copy"
cat > "$T/nopandoc/npx" <<S
#!/bin/sh
echo "\$*" > "$T/out/npx.args"; pwd > "$T/out/npx.cwd"; [ -f package.json ] && echo own > "$T/out/npx.root"
echo "<p>marked</p>"
S
chmod +x "$T/nopandoc/npx"
: > "$T/tmpdir/package.json"
rm -f "$T/out/"*
printf '# x\n' | env -u SSH_CONNECTION -u SSH_TTY CLIP_BACKEND=wayland TMPDIR="$T/tmpdir" XDG_CACHE_HOME="$T/cache" PATH="$T/nopandoc:/usr/bin:/bin" "$BASH" "$CLIP" --rich
grep -q 'marked@15.0.12' "$T/out/npx.args" 2>/dev/null && ok "npx marked is pinned" || bad "npx args: $(cat "$T/out/npx.args" 2>/dev/null)"
case "$(cat "$T/out/npx.cwd" 2>/dev/null)" in "$T/cache/clip-npx."*) ok "npx runs under the cache, not \$TMPDIR" ;; *) bad "npx cwd: $(cat "$T/out/npx.cwd" 2>/dev/null)" ;; esac
[ -f "$T/out/npx.root" ] && ok "the npx dir is its own npm project" || bad "no package.json in the npx dir"
[ -z "$(ls "$T/cache" 2>/dev/null)" ] && ok "the npx dir is removed" || bad "left behind: $(ls "$T/cache")"
printf x | env -u CLIP_BACKEND SSH_CONNECTION="1 2 3 4" CLIP_TTY="$T/tty" PATH="$T/bin:/usr/bin:/bin" "$BASH" "$CLIP" >/dev/null
[ -s "$T/tty" ] && grep -q '52;c;eA==' "$T/tty" && ok "over ssh it uses OSC 52" || bad "ssh backend"
printf x | CLIP_TTY="$T/no/such/tty" run osc52 >"$T/stdout" 2>"$T/err"; rc=$?
[ $rc = 1 ] && grep -q 'no terminal' "$T/err" && [ ! -s "$T/stdout" ] && ok "no terminal: error, nothing on stdout" || bad "no terminal rc=$rc"
printf x | CLIP_BACKEND=bogus run bogus --rich 2>"$T/err"; rc=$?
[ $rc = 2 ] && grep -q 'unknown backend' "$T/err" && ok "unknown backend exits 2" || bad "unknown backend rc=$rc"
printf '%s' "$text" > "$T/-dash"
(cd "$T" && run wayland -- -dash) && same "-- before a file name" "$T/out/wl-copy.in" "$text"
(cd "$T" && run wayland -dash 2>/dev/null </dev/null); [ $? = 2 ] && ok "a dash file name needs --" || bad "-dash without --"
run wayland "$T/note.txt" -- "$T/-dash" 2>/dev/null </dev/null; [ $? = 2 ] && ok "a second file after -- is refused" || bad "file -- file"
[ "$(run wayland -h 2>/dev/null </dev/null)" = "usage: clip [--rich] [file]" ] && ok "-h prints usage to stdout and exits 0" || bad "-h"
run wsl --bogus </dev/null 2>/dev/null; [ $? = 2 ] && ok "unknown flag exits 2" || bad "unknown flag"
run wsl </dev/null; [ $? = 0 ] && [ -f "$T/out/powershell.in" ] && [ ! -s "$T/out/powershell.in" ] && ok "empty input is passed on" || bad "empty input"
run wsl "$T/missing" 2>/dev/null; [ $? = 1 ] && ok "missing file exits 1" || bad "missing file"

exit $FAIL
