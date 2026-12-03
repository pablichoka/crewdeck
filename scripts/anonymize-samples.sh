#!/usr/bin/env bash
# Anonimiza datos personales del árbol versionado antes de publicar (D-16).
#
#   scripts/anonymize-samples.sh            sustituye en el sitio (idempotente)
#   scripts/anonymize-samples.sh --check    no escribe; sale 1 si queda algún valor real
#   scripts/anonymize-samples.sh FICHERO…   limita la acción a esos ficheros
#
# Los valores reales se leen en cada ejecución (whoami, hostname, ifconfig, git config) y
# nunca se guardan ni se imprimen: la salida solo da recuentos por categoría.
# Extras opcionales (separados por espacios): ANON_EXTRA_IPS, ANON_EXTRA_STRINGS.
#
# Marcadores: /Users/user · host.example · 192.0.2.10 · user@example.com
# Parches (vendor/patches/**): solo se reescribe la línea `From:` de la cabecera
# (antes del primer `---`), a `Crewdeck <crewdeck@localhost>`; los hunks no se tocan.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
mode=apply
if [ "${1:-}" = "--check" ]; then mode=check; shift; fi

if [ "$#" -gt 0 ]; then
  files=("$@")
else
  files=()
  while IFS= read -r f; do files+=("$f"); done < <(
    { git ls-files; git ls-files -o --exclude-standard; } |
      grep -v -e '^target/' -e '^contracts/samples/candidates/' -e '^scripts/anonymize-samples.sh$' |
      sort -u
  )
fi
text=()
for f in "${files[@]}"; do
  if [ -f "$f" ] && grep -Iq . "$f" 2>/dev/null; then text+=("$f"); fi
done
[ "${#text[@]}" -gt 0 ] || { echo "sin ficheros de texto"; exit 0; }

export A_MODE="$mode"
export A_USER A_HOST A_SHORT A_EMAIL A_NAME A_IPS A_EXTRA
A_USER=$(whoami)
A_HOST=$(hostname)
A_SHORT=$(hostname -s)
A_EMAIL=$(git config user.email || true)
A_NAME=$(git config user.name || true)
A_IPS="$( { ifconfig 2>/dev/null | awk '/inet /{print $2}' | grep -v '^127\.' || true
            echo "${ANON_EXTRA_IPS:-}" | tr ' ' '\n'; } | grep . || true)"
A_EXTRA="${ANON_EXTRA_STRINGS:-}"

perl -e '
  use strict; use warnings;
  my (%c, %files);
  my @ips   = grep { length } split /\n/, $ENV{A_IPS};
  my @extra = grep { length } split / /,  $ENV{A_EXTRA};
  my $apply = $ENV{A_MODE} eq "apply";
  my @rules;   # de lo más largo a lo más corto
  push @rules, ["email",    $ENV{A_EMAIL}, "user\@example.com"] if length $ENV{A_EMAIL};
  push @rules, ["hostname", $ENV{A_HOST},  "host.example"]      if length $ENV{A_HOST};
  push @rules, ["hostname", $ENV{A_SHORT}, "host.example"]
    if length $ENV{A_SHORT} && $ENV{A_SHORT} ne $ENV{A_HOST};
  push @rules, ["ip", $_, "192.0.2.10"] for @ips;
  if (length $ENV{A_USER}) {
    push @rules, ["usuario", "/Users/$ENV{A_USER}", "/Users/user"];
    push @rules, ["usuario", "/home/$ENV{A_USER}",  "/home/user"];
    push @rules, ["usuario", $ENV{A_USER}, "user"];
  }
  push @rules, ["nombre", $ENV{A_NAME}, "Crewdeck"] if length $ENV{A_NAME};
  push @rules, ["extra", $_, "redacted"] for @extra;
  push @rules, ["ruta-notas", "~/AIT" . "alentum/", "~/notes/"];
  push @rules, ["ip", qr/\b192\.168\.\d{1,3}\.\d{1,3}\b/, "192.0.2.10"];
  for my $f (@ARGV) {
    open my $in, "<:raw", $f or die "$f: $!";
    my $t = do { local $/; <$in> }; close $in;
    my $o = $t;
    if ($f =~ m{^vendor/patches/}) {
      my ($head, $rest) = split /(?=^---\n)/m, $o, 2; $rest //= "";
      my $new = $head;
      $new =~ s/^From: (?!Crewdeck <crewdeck\@localhost>$).*$/From: Crewdeck <crewdeck\@localhost>/m;
      if ($new ne $head) { $c{"parche-autor"}++; $files{$f} = 1; }
      $o = $new . $rest;
    } else {
      for my $r (@rules) {
        my ($cat, $pat, $rep) = @$r;
        my $re = ref $pat ? $pat : qr/\Q$pat\E/;
        my $n = () = $o =~ /$re/g;
        next unless $n;
        $c{$cat} += $n; $files{$f} = 1;
        $o =~ s/$re/$rep/g;
      }
    }
    if ($apply && $o ne $t) { open my $out, ">:raw", $f or die; print $out $o; close $out; }
  }
  my $tot = 0; $tot += $_ for values %c;
  printf STDERR "%s\t%d\n", $_, $c{$_} for sort keys %c;
  printf STDERR "ficheros\t%d\n", scalar keys %files;
  exit($apply ? 0 : ($tot ? 1 : 0));
' "${text[@]}"
