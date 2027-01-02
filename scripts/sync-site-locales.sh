#!/usr/bin/env bash
set -euo pipefail
umask 022

cd "$(dirname "$0")/.."
CLI="${TRANSLATOR_AGENT_CLI:-github:rchasman/translator-agent#70787f939477630229e60889d1f909af967bfd3a}"
LOCALES="ar,cs,da,de,el,es,fa,fi,fil,fr,hi,hu,id,it,ja,ko,mk,ms,nl,pl,pt,ro,ru,sv,th,tr,vi,yue,zh"
CATALOG_DIR="site/.translator"
MAX_SPEND="${TRANSLATOR_MAX_SPEND:-5}"

usage() {
    echo "Usage: $0 {quote|sync}" >&2
    exit 2
}

run_cli() {
    bunx --package "$CLI" translator-agent "$@"
}

normalize_locale_html() {
    local locale=$1 src=$2 dst=$3
    LOCALE="$locale" perl -CSDA -pe '
        my $loc = $ENV{LOCALE};
        s{\./(style\.css|app\.js|liquid\.js|sims-gpu\.js|favicon\.png|apple-touch-icon\.png|img/|media/|fonts/)}{../$1}g;
        s{<link rel="canonical" href="https://blood-fall\.vercel\.app/">}{<link rel="canonical" href="https://blood-fall.vercel.app/$loc/">}g;
        if (/<html\b/) {
            if (/data-locale="[^"]*"/) {
                s/data-locale="[^"]*"/data-locale="$loc"/;
            } else {
                s/<html\b/<html data-locale="$loc"/;
            }
        }
        s{<option value="en" selected>}{<option value="en">}g;
        s{<option value="\Q$loc\E">}{<option value="$loc" selected>}g;
        s/\x{2014}/, /g;
    ' "$src" > "$dst"
}

cmd=${1:-sync}
case $cmd in
    quote)
        run_cli quote -s site/index.html --catalog "$CATALOG_DIR" -l "$LOCALES" --json
        ;;
    sync)
        if [[ -z ${TRANSLATOR_API_KEY:-} ]]; then
            echo "TRANSLATOR_API_KEY is required for hosted transcreation." >&2
            exit 1
        fi
        run_cli translate -s site/index.html --catalog "$CATALOG_DIR" -l "$LOCALES" \
            --rail remote --max-spend "$MAX_SPEND"
        run_cli verify -s site/index.html --catalog "$CATALOG_DIR" -l "$LOCALES"

        tmp=$(mktemp -d "${TMPDIR:-/tmp}/bloodfall-i18n.XXXXXXXX")
        trap 'rm -rf "$tmp"' EXIT
        run_cli build -s site/index.html --catalog "$CATALOG_DIR" -l "$LOCALES" -o "$tmp/out"

        IFS=',' read -r -a locale_list <<< "$LOCALES"
        for locale in "${locale_list[@]}"; do
            built="$tmp/out/$locale/index.html"
            if [[ ! -f $built ]]; then
                echo "Missing built locale page: $built" >&2
                exit 1
            fi
            mkdir -p "site/$locale"
            normalize_locale_html "$locale" "$built" "site/$locale/index.html"
        done
        echo "Synced ${#locale_list[@]} localized pages under site/."
        ;;
    *)
        usage
        ;;
esac
