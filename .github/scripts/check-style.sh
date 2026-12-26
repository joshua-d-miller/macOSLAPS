#!/bin/bash
: <<'HEADER'
===============================================================================
 macOSLAPS | CI | check-style.sh
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-11-11
 Updated:   2026-12-23

 Purpose:
     Every code, workflow and config file opens with the project's header
     (what it's for, who wrote it, and its changelog), its header, divider
     and box lines fit in 79 columns, and box frames match their titles.
     Files not converted yet are listed in .github/style-pending.txt; that
     list only shrinks.

     Not covered: Markdown, JSON (no comments), plists and other XML (a
     comment can't hold the header's dashed line), the Xcode project and
     plain lists such as .gitignore.

 Usage:
     bash .github/scripts/check-style.sh
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-23   joshua    Checks JavaScript, Python, PowerShell, CSS,
                        claude    YAML, TOML, LDIF and .strings files too, the
                                  Created line, that Updated is the newest
                                  changelog date, and the boxes' frames.
 4.0.0     2026-11-11   joshua    New file.
                        claude
===============================================================================
HEADER
# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### --------------- ###
### | Which files | ###
### --------------- ###
### Every file tracked by git that can hold the header, minus the pending   ###
### list.                                                                   ###
cd "$(dirname "$0")/../.." || exit 2
PENDING=.github/style-pending.txt
FAILURES=0
mapfile -t FILES < <(git ls-files '*.swift' '*.sh' '*.zsh' '*.js' '*.py' '*.ps1' '*.css' \
    '*.yml' '*.yaml' '*.toml' '*.ldif' '*.strings' 'packaging/*-scripts/*' | grep -vxFf <(grep -v '^#' "$PENDING" | sed '/^$/d'))

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ---------- ###
### | Header | ###
### ---------- ###
### The title line, Version, Author, Created, Updated and CHANGELOG must be ###
### in the first 200 lines (after a # where the file has no block comments),###
### and Updated is the newest date in the changelog.                        ###
for f in "${FILES[@]}"; do
    top=$(head -200 "$f" | sed 's/^#//')
    for pattern in '^ macOSLAPS \| ' '^ Version: {3}[0-9]+\.[0-9]+\.[0-9]+$' '^ Author: {4}[^ ]' \
                   '^ Created: {3}[0-9]{4}-[0-9]{2}-[0-9]{2}$' \
                   '^ Updated: {3}[0-9]{4}-[0-9]{2}-[0-9]{2}$' '^ CHANGELOG$'; do
        grep -Eq "$pattern" <<< "$top" || { echo "::error file=$f::header is missing /$pattern/"; FAILURES=$((FAILURES + 1)); }
    done
    updated=$(sed -n 's/^ Updated:   //p' <<< "$top" | head -1)
    newest=$(grep -oE '^ v?[0-9.]+ +[0-9]{4}-[0-9]{2}-[0-9]{2}' <<< "$top" | awk '{print $2}' | sort | tail -1)
    [ "$updated" = "$newest" ] || { echo "::error file=$f::Updated is $updated, the newest changelog entry $newest"; FAILURES=$((FAILURES + 1)); }
done

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ------------------------ ###
### | 79 columns and boxes | ###
### ------------------------ ###
### Header lines, boxes and :::: dividers. A box's title has a frame of its ###
### own length above and below it, under a divider.                         ###
for f in "${FILES[@]}"; do
    awk -v f="$f" '
        function err(line, text) { printf "::error file=%s,line=%d::%s\n", f, line, text; errors++ }
        /^#?===/ { in_header = 1 }
        /^HEADER$/ || /^(\*\/|#>|""")$/ || /^[^#]/ && hash { in_header = 0 }
        /^#===/ { hash = 1 }
        (in_header || /(###|\/\/|\/\*.*\*\/)$/ || /:::::::::/) && length($0) > 79 &&
            (in_header || /^[[:space:]]*(#|\/\/|\/\*)/) { err(NR, "longer than 79 columns") }
        want != "" { if ($0 != want) err(NR, "the box frame does not match its title"); want = "" }
        /^[[:space:]]*(#|###|\/\/|\/\*) \| .+ \| (#|###|\/\/|\*\/)$/ && prev ~ /---/ {
            title = $0; sub(/^[^|]*/, "", title); sub(/[^|]*$/, "", title)
            dashes = title; gsub(/./, "-", dashes)
            at = index($0, "|")
            want = substr($0, 1, at - 1) dashes substr($0, at + length(title))
            if (prev != want) err(NR - 1, "the box frame does not match its title")
            if (before !~ /::::::::::/) err(NR - 2, "no :::: divider above the box")
        }
        { before = prev; prev = $0 }
        END { exit errors > 0 }' "$f" || FAILURES=$((FAILURES + 1))
done

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ---------------- ###
### | Pending list | ###
### ---------------- ###
### Every listed file must still exist, so the list can't hide renamed      ###
### files.                                                                  ###
while read -r f; do
    [[ -z "$f" || "$f" == \#* ]] && continue
    [ -e "$f" ] || { echo "::error::$PENDING lists $f, which doesn't exist"; FAILURES=$((FAILURES + 1)); }
done < "$PENDING"

echo "Checked ${#FILES[@]} files; $(grep -cv '^#\|^$' "$PENDING") still pending."
[ "$FAILURES" -eq 0 ]
