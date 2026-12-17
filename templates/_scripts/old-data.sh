#!/bin/bash
# old-data.sh changed BASE        did saved data change shape since BASE, and is there a sample to test it?
# old-data.sh pack STORE DEST     turn a saved SwiftData store into one sample file
#
# People who update an app bring data saved by the version they had (#147).
# Samples of that data live in an OldData folder inside a test target, one file
# per release, named for it: OldData/1.2.0.store. A test opens each one with
# today's code. See templates/_conventions/OLD-DATA.md. Run from the project
# root; BASE is compared with the working tree, new files included.
#
# "changed" prints, tab-separated:
#   STORED   type  file  what changed    a @Model, or a type saved inside one
#   MAYBE    type  file  what changed    a Codable type; matters only if it is written to disk
#   SAMPLE   version  file  tested | no test opens it | ignored by git
#   MISSING  version  -  why             the last release's data has no usable sample
# Exits 0 when there is nothing to do or the samples cover it, 1 when stored
# data changed and the last release has no tested sample, 2 when it couldn't run.
# It reads SwiftData and Codable declarations, not Core Data models,
# UserDefaults or Keychain. Changed default values aren't listed.
#
# "pack" folds the store's -wal file in, checks the result, and lists models
# with no rows and fields that are never set as EMPTY: the sample can't show
# whether those survive. It can't tell when a list or nested struct is empty.
# Exits 0 when nothing is EMPTY, 1 when something is (the file is written
# anyway), 2 when it couldn't (DEST exists, not a store, no rows at all).
set -u
die() { echo "old-data: $1" >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/old-data.XXXXXX") || exit 2; trap 'rm -rf "$tmp"' EXIT

if [ "${1:-}" = pack ] && [ $# -eq 3 ]; then
  command -v sqlite3 >/dev/null || die "sqlite3 not found"
  [ -f "$2" ] || die "no such store: $2"
  [ ! -e "$3" ] || die "$3 already exists; samples of a release never change"
  for x in "" -wal -shm; do [ ! -f "$2$x" ] || cp "$2$x" "$tmp/s$x" || die "can't read $2$x"; done
  sqlite3 "$tmp/s" 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;' >/dev/null 2>&1 || die "$2 isn't a SwiftData store"
  [ "$(sqlite3 "$tmp/s" 'PRAGMA integrity_check;' 2>/dev/null)" = ok ] || die "$2 is damaged"
  models=$(sqlite3 "$tmp/s" "SELECT Z_NAME FROM Z_PRIMARYKEY WHERE Z_ENT < 16000 ORDER BY Z_NAME;" 2>/dev/null) && [ -n "$models" ] || die "$2 isn't a SwiftData store"
  empty=0; rows=0
  for m in $models; do
    t=Z$(printf %s "$m" | tr '[:lower:]' '[:upper:]')
    n=$(sqlite3 "$tmp/s" "SELECT count(*) FROM $t;" 2>/dev/null) || continue   # a subclass shares its parent's table
    rows=$((rows + n)); if [ "$n" = 0 ]; then empty=1; printf 'EMPTY\t%s\tno rows\n' "$m"; continue; fi
    printf 'ROWS\t%s\t%s\n' "$m" "$n"
    for c in $(sqlite3 "$tmp/s" "SELECT name FROM pragma_table_info('$t') WHERE name NOT IN ('Z_PK','Z_ENT','Z_OPT') AND name NOT LIKE 'Z\\_FOK%' ESCAPE '\\';"); do
      [ "$(sqlite3 "$tmp/s" "SELECT count(\"$c\") FROM $t;")" != 0 ] || { empty=1; printf 'EMPTY\t%s\t%s is never set\n' "$m" "${c#Z}"; }
    done
  done
  [ $rows -gt 0 ] || die "$2 has no rows; nothing to test with"
  mkdir -p "$(dirname "$3")" && cp "$tmp/s" "$3" || die "can't write $3"
  exit $empty
fi

[ "${1:-}" = changed ] && [ $# -eq 2 ] || { echo "usage: old-data.sh changed BASE | pack STORE DEST" >&2; exit 2; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "not inside a git repository"
git rev-parse -q --verify "$2^{commit}" >/dev/null || die "no such commit: $2"
OD_BASE="$2" perl - <<'PERL'
use strict; use warnings;
sub git_ { open(my $p, '-|', 'git', '-c', 'core.quotepath=off', @_) or exit 2; local $/; my $s = <$p>; close $p; $s // '' }
my $test = qr{(^|/)[^/]*Tests?/|Tests?\.swift$}; my $junk = qr{(^|/)(Pods|\.build|DerivedData|Generated|build|Carthage|checkouts)/};
sub sources {   # path → text of the app's Swift files at a commit, or now
  my $at = shift; my %s;
  if (defined $at) {
    for (split /\n/, git_('grep', '-lE', '--full-name', 'Model|Codable|Decodable|VersionedSchema|enum |struct ', $at, '--', '*.swift')) {
      s/^\Q$at\E://; next if /$test/ || /$junk/; $s{$_} = git_('show', "$at:$_");
    }
  } else {
    for my $f (split /\n/, git_('ls-files', '--cached', '--others', '--exclude-standard', '--', '*.swift')) {
      next if $f =~ $test || $f =~ $junk; open my $h, '<', $f or next; local $/; $s{$f} = <$h> // '';
    }
  }
  \%s;
}
sub closing { my ($m, $at) = @_; my $d = 0; pos($m) = $at; while ($m =~ /"(?:\\.|[^"\\\n])*"|([\{\(\[])|([\}\)\]])/g) { if (defined $1) { $d++ } elsif (defined $2) { return pos($m) if --$d == 0 } } length $m }
my $attr = qr/\@\w+(?:\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))?/;
sub shapes {
  my ($src) = @_; my %t; my %codable;
  for my $f (sort keys %$src) {
    my $s = $src->{$f};
    $s =~ s{("(?:\\.|[^"\\\n])*")|//[^\n]*|/\*.*?\*/}{defined $1 ? $1 : ' '}gse;
    my @open;
    while ($s =~ /((?:(?:$attr|public|private|fileprivate|internal|final|open|indirect|nonisolated)\s+)*)\b(class|struct|enum|actor|extension)\s+(\w+(?:\.\w+)*)([^{}]*)\{/g) {
      my ($pre, $kind, $name, $head, $at) = ($1, $2, $3, $4, pos($s) - 1); next if $kind eq 'class' && $name =~ /^(func|var)$/;
      my $end = closing($s, $at); my $after = pos $s; @open = grep { $_->[1] > $at } @open;
      my $full = join '.', (map { $_->[0] } @open), $name; push @open, [$full =~ /([^.]+)$/, $end];
      $codable{$name} = 1 if $head =~ /\b(Codable|Decodable)\b/;
      next if $kind eq 'extension' || $kind eq 'actor';
      my $body = substr $s, $at + 1, $end - $at - 2; my $flat = '';   # inner blocks become {}, except observers
      my $i = 0; while ($body =~ /"(?:\\.|[^"\\\n])*"|\{/g) { my $q = substr $body, $-[0], 1; next if $q eq '"'; my $o = $-[0]; my $c = closing($body, $o); my $in = substr $body, $o, $c - $o; $flat .= substr($body, $i, $o - $i) . ($in =~ /^\{\s*(willSet|didSet)\b/ ? '' : '{}'); $i = $c; pos($body) = $c }
      $flat .= substr $body, $i;
      my %p; 
      if ($kind eq 'enum') { while ($flat =~ /\bcase\s+([^\n;]+)/g) { my $c = $1; $c =~ s/\s+//g; $p{"case $_"} = 1 for $c =~ /((?:[^,()]|\((?:[^()]|\([^()]*\))*\))+)/g } }
      while ($flat =~ /((?:(?:$attr|\w+(?:\(set\))?)[ \t\n]+)*?)\b(var|let)\s+`?(\w+)`?[ \t]*(?::[ \t]*([^\n=\{;]+?))?[ \t]*(=[ \t]*[^\n;]*?)?[ \t]*(\{\})?[ \t]*(?=[\n;]|\z)/g) {
        my ($m, $n, $ty, $def, $block) = ($1, $3, $4, $5, $6); next if $m =~ /\b(static|lazy)\b|\@Transient\b/ || ($block && !defined $def);
        next if $2 eq 'let' && defined $def && $kind ne 'class'; next if $kind eq 'enum';
        my $a = join ' ', grep { !/^\@(MainActor|ObservationIgnored|available)/ } $m =~ /$attr/g;
        $p{join ' ', grep { $_ ne '' } $a, "var $n" . (defined $ty ? ": $ty" : ' ' . ($def // ''))} = 1;
      }
      $t{$full} = { file => $f, props => \%p, model => $pre =~ /\@Model\b/ ? 1 : 0, schema => $head =~ /\bVersionedSchema\b/ ? 1 : 0, codable => $head =~ /\b(Codable|Decodable)\b/ ? 1 : 0, name => $name };
      pos($s) = $after;
    }
  }
  $_->{codable} ||= $codable{ $_->{name} } || 0 for values %t;
  # Types used inside a model are stored with it.
  my %by; push @{ $by{ $_->{name} } }, $_ for values %t; my @q = grep { $_->{model} } values %t; $_->{stored} = 1 for @q;
  while (my $x = shift @q) { for my $p (keys %{ $x->{props} }) { for my $w ($p =~ /\b([A-Z]\w*)/g) { for my $y (grep { !$_->{stored} } @{ $by{$w} // [] }) { $y->{stored} = 1; push @q, $y } } } }
  \%t;
}
sub diff {   # what changed for data that was already saved
  my ($a, $b) = @_; my @d;
  for my $n (sort keys %$a) {
    my ($o, $w) = ($a->{$n}, $b->{$n}); my $kind = $o->{stored} || ($w && $w->{stored}) ? 'STORED' : $o->{codable} ? 'MAYBE' : next;
    if (!$w) { push @d, [$kind, $n, $o->{file}, 'removed or renamed']; next }
    my @c = ((map { "- $_" } grep { !$w->{props}{$_} } sort keys %{ $o->{props} }), (map { "+ $_" } grep { !$o->{props}{$_} } sort keys %{ $w->{props} }));
    push @d, [$kind, $n, $w->{file}, join '; ', @c] if @c;
  }
  push @d, map { ['STORED', $_, $b->{$_}{file}, 'new schema version'] } grep { $b->{$_}{schema} && !$a->{$_} } sort keys %$b;
  @d;
}

my $now = shapes(sources());
my @d = diff(shapes(sources($ENV{OD_BASE})), $now);
print join("\t", @$_), "\n" for sort { $b->[0] cmp $a->[0] } @d;
my $changed = grep { $_->[0] eq 'STORED' } @d;

sub key { my $v = shift; $v =~ s/^v//; join '.', map { sprintf '%06d', $_ } split /\./, $v }
my %tag = map { my $t = $_; (my $v = $t) =~ s/^v//; ($v => $t) } grep { /^v?\d+(\.\d+)+$/ } split /\n/, git_('tag', '--merged', 'HEAD');
my ($last) = sort { key($b) cmp key($a) } keys %tag;
my @samples = grep { m{(^|/)OldData/} && !/$junk/ && !m{/\.[^/]*$} && !/-(wal|shm)$/ } split /\n/, git_('ls-files', '--cached', '--others', '--', '*OldData/*');
my $tests = ''; for my $f (grep { /$test/ && !/$junk/ } split /\n/, git_('ls-files', '--cached', '--others', '--exclude-standard', '--', '*.swift')) { open my $h, '<', $f or next; local $/; my $s = <$h> // ''; $s =~ s{("(?:\\.|[^"\\\n])*")|//[^\n]*|/\*.*?\*/}{defined $1 ? $1 : ' '}gse; $tests .= $s }
my %good;
for my $f (sort @samples) {
  next unless -f $f; my ($v) = $f =~ m{([^/]+)$}; $v =~ s/\.[A-Za-z]\w*$//; $v =~ s/^v//;
  my $st = system('git', 'check-ignore', '-q', '--', $f) == 0 ? 'ignored by git' : $tests =~ /"(?:[^"\n]*\/)?v?\Q$v\E(?:\.[A-Za-z]\w*)?"/ ? 'tested' : 'no test opens it';
  $good{$v} = 1 if $st eq 'tested'; print "SAMPLE\t$v\t$f\t$st\n";
}
if (!defined $last) { print "No release tag yet, so nobody has older data.\n"; exit 0 }
my $covered = $good{$last}; my $why = 'no tested sample of the last release';
my $atlast;
if (!$covered) {
  $atlast = shapes(sources($tag{$last}));
  if (!grep { $_->{stored} } values %$atlast) { print "The last release ($last) saved no SwiftData models.\n"; exit 0 }
  # An older sample is as good when nothing saved changed up to the last release.
  for my $v (grep { $tag{$_} } sort { key($b) cmp key($a) } keys %good) { if (!grep { $_->[0] eq 'STORED' } diff(shapes(sources($tag{$v})), $atlast)) { $covered = 1; last } last }
}
print "MISSING\t$last\t-\t$why\n" unless $covered;
print $changed ? "Stored data changed in $changed type" . ($changed == 1 ? '' : 's') . ".\n" : "Stored data didn't change.\n";
exit($changed && !$covered ? 1 : 0);
PERL
