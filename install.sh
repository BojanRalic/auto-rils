#!/bin/zsh
# Installs or updates Auto Rils:
#   curl -fsSL https://raw.githubusercontent.com/BojanRalic/auto-rils/main/install.sh | zsh
# The app runs the same script to update itself: install.sh --dest <folder> --wait <pid>
# Everything sits in a function, so a half-downloaded script does nothing.
main() {
  emulate -L zsh; setopt err_return pipe_fail
  local base="${AUTO_RILS_BASE:-https://github.com/BojanRalic/auto-rils/releases/latest/download}" dest="" pid=""
  while (( $# )); do case "$1" in --dest) dest="$2"; shift 2;; --wait) pid="$2"; shift 2;; *) fail "Nepoznata opcija: $1"; return 1;; esac; done

  [[ "$(uname -s)" == Darwin && "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] || { fail "Auto Rils radi samo na Mac računaru sa Apple čipom (M1 ili noviji)."; return 1 }
  local os="$(sw_vers -productVersion)"; local -a v=(${(s:.:)os})
  (( v[1] > 13 || (v[1] == 13 && ${v[2]:-0} >= 3) )) || { fail "Potreban je macOS 13.3 ili noviji. Ovaj Mac ima $os. Novija verzija je u System Settings, General, Software Update."; return 1 }
  if [[ -z "$pid" ]] && pgrep -xq "Auto Rils"; then fail "Auto Rils je otvoren. Zatvori ga (Command + Q) i pokreni komandu ponovo."; return 1; fi
  if [[ -z "$dest" ]]; then dest=/Applications; [[ -w "$dest" ]] || { dest="$HOME/Applications"; mkdir -p "$dest" }; fi
  [[ -w "$dest" ]] || { fail "Nemam dozvolu da pišem u folder $dest."; return 1 }

  TMP="$(mktemp -d)"; SWAP=""; FRESH=""; trap cleanup EXIT; trap 'cleanup; exit 130' INT TERM HUP
  # Downloads left by an attempt that was cut off more than a day ago.
  local d; for d in "${TMP:h}"/tmp.*/Auto-Rils*.zip(Nm+0); do rm -rf "${d:h}"; done
  local new="$TMP/new/Auto Rils.app" app="$dest/Auto Rils.app"
  if ! update; then
    say_ "Preuzimam Auto Rils sa modelima za govor (oko 400 MB)"
    fetch Auto-Rils || { fail "Preuzimanje nije uspelo. Proveri internet i pokušaj ponovo."; return 1 }
  fi
  codesign --verify --deep --strict "$new" 2>/dev/null || { fail "Preuzeti program je oštećen. Pokušaj ponovo."; return 1 }

  if [[ -n "$pid" ]]; then
    print -r -- "SPREMNO"          # the app quits when it reads this line
    exec >/dev/null 2>&1           # its end of the pipe is about to close
    local i; for i in {1..120}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.25; done
    if kill -0 "$pid" 2>/dev/null; then return 1; fi
  fi

  # The old version steps aside first; cleanup brings it back if the copy fails or is interrupted.
  [[ -e "$app" ]] || FRESH=1
  SWAP="$app"
  if [[ -e "$app" ]]; then mv "$app" "$TMP/old.app"; fi
  if ! ditto "$new" "$app"; then fail "Kopiranje u $dest nije uspelo."; return 1; fi
  SWAP=""

  if [[ -z "$pid" ]]; then
    filmcraft "$dest" || say_ "FilmCraft nije instaliran. Preuzmi ga sa https://github.com/storytold/filmcraft/releases/latest"
    layout "$app/Contents/Resources/filmcraft-layout.json" || say_ "Rasporedi za FilmCraft nisu dodati. Sve ostalo radi."
    say_ "Gotovo. Auto Rils je u folderu $dest i sada se otvara."
  fi
  [[ -n "$AUTO_RILS_NO_OPEN" ]] || open "$app"
}
# Runs at every ending, also after Ctrl-C: nothing old or half-downloaded stays on the Mac.
cleanup() {
  if [[ -n "$SWAP" && -e "$TMP/old.app" ]]; then rm -rf "$SWAP"; mv "$TMP/old.app" "$SWAP"
  elif [[ -n "$SWAP" && -n "$FRESH" ]]; then rm -rf "$SWAP"; fi
  if [[ -d "$TMP/fc" ]]; then hdiutil detach -quiet -force "$TMP/fc" 2>/dev/null || true; fi
  rm -rf "$TMP"
}
say_() { print -r -- "• $*" }
fail() { print -r -- "GREŠKA: $*" }
# Continues where a broken connection stopped, up to ten times.
get() {
  local i r; for i in {1..10}; do
    curl -fL -C - --connect-timeout 20 --speed-limit 1000 --speed-time 30 $([[ -t 2 ]] && print -- --progress-bar || print -- -sS) -o "$2" "$1" && return 0 || r=$?
    [[ $r == 22 ]] && return 1; sleep 2 # 22: the server has no such file
  done; return 1
}
# Downloads and unpacks one zip of the release.
fetch() { rm -rf "$TMP/new"; get "$base/$1.zip" "$TMP/$1.zip" && get "$base/$1.zip.sha256" "$TMP/$1.sum" && check "$TMP/$1.zip" "$(cut -d' ' -f1 "$TMP/$1.sum")" && ditto -x -k "$TMP/$1.zip" "$TMP/new" }
# With a version that already carries the speech models only the rest is downloaded. Fails if the models have changed since.
update() {
  local models="$app/Contents/Resources/models"; [[ -d "$models" ]] || return 1
  say_ "Preuzimam novu verziju (oko 50 MB)"
  fetch Auto-Rils-bez-modela && { cp -Rc "$models" "$new/Contents/Resources/" 2>/dev/null || cp -R "$models" "$new/Contents/Resources/" } && codesign --verify --deep --strict "$new" 2>/dev/null
}
check() { [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$2" ]] }

# FilmCraft exports the finished video. This exact version was tried with Auto Rils; FilmCraft updates itself later.
filmcraft() {
  local v=0.21.1 sum=9863884af2e4cb3ef357d5ddd373f62c624d62f8fec9f31d09a136b243d533c3 a
  for a in /Applications/FilmCraft.app "$HOME/Applications/FilmCraft.app"; do [[ -d "$a" ]] && { say_ "FilmCraft je već instaliran."; return 0 }; done
  say_ "Preuzimam FilmCraft $v (oko 130 MB), program u kome se rils čuva kao video"
  get "https://github.com/storytold/filmcraft/releases/download/v$v/filmcraft-$v-macos-universal.dmg" "$TMP/fc.dmg" || return 1
  check "$TMP/fc.dmg" "$sum" || return 1
  mkdir -p "$TMP/fc"; hdiutil attach -quiet -nobrowse -readonly -mountpoint "$TMP/fc" "$TMP/fc.dmg" || return 1
  # Finder marks on the disk image fail --strict, so this checks who signed the app instead.
  local ok=0; codesign --verify --deep -R '=anchor apple generic and certificate leaf[subject.OU] = "DJ6XS33FX8"' "$TMP/fc/FilmCraft.app" 2>/dev/null && ditto "$TMP/fc/FilmCraft.app" "$1/FilmCraft.app" || ok=1
  hdiutil detach -quiet "$TMP/fc"; return $ok
}

# Adds the "Mobilni 9/16" and "Desktop 16/9" workspaces to FilmCraft and opens the first one by default.
# Other workspaces stay, and one of the same name is left as it is, with the user's own changes.
layout() {
  local file="${AUTO_RILS_FILMCRAFT_DATA:-$HOME/Library/Application Support/FilmCraft}/workspaces.json" r
  if [[ -z "$AUTO_RILS_FILMCRAFT_DATA" ]] && pgrep -xq FilmCraft; then say_ "FilmCraft je otvoren, pa rasporedi nisu dodati. Zatvori ga i pokreni komandu ponovo."; return 0; fi
  mkdir -p "${file:h}"
  r="$(osascript -l JavaScript - "$1" "$file" 2>/dev/null <<'JS'
ObjC.import("Foundation")
function run([from, to]) {
  const read = p => { const s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null); return s.isNil() ? null : s.js }
  const ours = [].concat(JSON.parse(read(from))), old = read(to), all = old === null ? {} : JSON.parse(old)
  if (!Array.isArray(all.saved)) all.saved = []
  const add = ours.filter(w => !all.saved.some(o => o.name === w.name))
  if (!add.length) return "ima"
  all.saved.push(...add)
  if (add.includes(ours[0])) all.current = ours[0].name // someone who already has it keeps the workspace they left open
  return $(JSON.stringify(all, null, 2)).writeToFileAtomicallyEncodingError(to, true, $.NSUTF8StringEncoding, null) ? "dodat " + add.map(w => "„" + w.name + "“").join(", ") : "greska"
}
JS
)" || return 1
  case "$r" in dodat\ *) say_ "Dodato u FilmCraft, rasporedi prozora: ${r#dodat }.";; ima) say_ "Rasporedi prozora već postoje u FilmCraft-u.";; *) return 1;; esac
}
main "$@"
