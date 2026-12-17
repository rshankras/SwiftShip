#!/bin/bash
# test-weakening.sh BASE    compare the tests with the commit BASE
#
# Lists tests that now prove less than they did: an agent can turn a failing
# test green by changing the test instead of the code (#146). Used by
# /apple:verify and /apple:review. Run from the project root. BASE is compared
# with the working tree, uncommitted changes included.
#
# Prints, tab-separated:  KIND  what  file:line  detail
#   REMOVED   a test is gone, or was renamed so that it no longer runs
#   SKIPPED   a test, suite or test plan now skips or expects the failure
#   FEWER     a test (or the helpers in a file) makes fewer checks
#   CHANGED   same number of checks, but a check that was there was altered
#   LOOSER    a shared precision, accuracy or tolerance was relaxed
#   SNAPSHOT  a reference image was re-recorded or deleted
#   BASELINE  .coverage-baseline went down or .swiftlint-baseline.json grew
# then one total line. Exits 0 when nothing is listed, 1 when something is,
# 2 when it couldn't run.
#
# These are facts, not verdicts: a spec change is a good reason for any of
# them. New tests, added checks, and tests moved or renamed without other
# changes aren't listed. Checks that can't fail, like XCTAssertTrue(true),
# don't count as checks. Reads XCTest and Swift Testing. It can't see a test
# that was added and then loosened after BASE.
set -u
[ $# -eq 1 ] || { echo "usage: test-weakening.sh BASE" >&2; exit 2; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "test-weakening: not inside a git repository" >&2; exit 2; }
git rev-parse -q --verify "$1^{commit}" >/dev/null || { echo "test-weakening: no such commit: $1" >&2; exit 2; }
TW_BASE="$1" perl - <<'PERL'
use strict; use warnings;
my $base = $ENV{TW_BASE};
sub out_of { open(my $p, '-|', 'git', '-c', 'core.quotepath=off', @_) or exit 2; local $/; my $s = <$p>; close $p; $s // '' }
sub before { out_of('show', "$base:./$_[0]") }
sub now { open my $h, '<', $_[0] or return ''; local $/; my $s = <$h>; $s // '' }

my %status;   # path → A, M, D
for (split /\n/, out_of('diff', '--name-status', '--no-renames', '--no-ext-diff', '--relative', $base)) { my ($s, $f) = split /\t/, $_, 2; $status{$f} = substr $s, 0, 1 }
$status{$_} //= 'A' for split /\n/, out_of('ls-files', '--others', '--exclude-standard');

# Same length as the source, with comments, string text and "#if false" code blanked.
sub blank { my $x = shift; $x =~ s/[^\n]/ /g; $x }
sub mask {
  my $s = shift;
  $s =~ s{(//[^\n]*|/\*.*?\*/|(#+)".*?"\2|"""(?:\\.|.)*?"""|"(?:\\.|[^"\\\n])*")}{blank($1)}gse;
  $s =~ s{(^[ \t]*\#if[ \t]+(?:false|0)\b.*?^[ \t]*\#(?:endif|else))}{blank($1)}gmse;
  $s;
}
sub closing {   # offset just past the bracket that closes the one at $at
  my ($m, $at) = @_; my $d = 0; pos($m) = $at;
  while ($m =~ /[\(\[\{]|([\)\]\}])/g) { if ($1) { return pos($m) if --$d == 0 } else { $d++ } }
  length $m;
}
sub squash { my $x = shift; $x =~ s{\s+}{}g; $x }

my $check = qr/(?:\bXCT(?:Assert\w*|Fail|Unwrap)|\b(?:assert|verify|expect)[A-Z]\w*|#(?:expect|require)|\bIssue\.record|\bconfirmation)\s*(?=\()/;
my $skip = qr/\bXCTSkip\w*|\bXCTExpectFailure|\bwithKnownIssue|\.disabled\b|\.enabled\s*\(\s*if/;
sub checks {   # every check in a stretch of code that could fail, as written
  my ($src, $msk) = @_; my @c;
  while ($msk =~ /($check)/g) {
    my ($from, $open) = ($-[1], pos $msk);
    next if substr($msk, 0, $from) =~ /\bfunc\s+$/;
    my $c = squash(substr $src, $from, closing($msk, $open) - $from);
    next if $c =~ /^(?:XCTAssert(?:True)?|#expect|#require)\((?:Bool\()?true\b/ || $c =~ /^XCTAssertFalse\(false\b/ || $c =~ /^XCTAssertEqual\(([^,()]+),\1[,)]/ || $c =~ /\|\|true\)/ || $c =~ /^#expect\(([^=()]+)==\1\)/;
    push @c, $c;
  }
  @c;
}
sub count { my ($re, $s) = @_; my $n = () = $s =~ /$re/g; $n }

# The tests in one file, and what is left when they are taken out.
sub read_tests {
  my ($file, $src) = @_; my $msk = mask($src); my (@types, %t);
  while ($msk =~ /\b(?:class|struct|enum|actor|extension)\s+([A-Z]\w*)[^{};]*\{/g) { push @types, [$1, $-[0], closing($msk, pos($msk) - 1)] }
  my $rest = $msk; my $restsrc = $src;
  while ($msk =~ /((?:(?:\@\w+(?:\s*\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))?|private|fileprivate|static|final|override|public|internal|open|nonisolated)\s+)*)func\s+(?:`([^`\n]+)`|(\w+))\s*(?:<[^>{]*>)?\s*(?=\()/g) {
    my ($pre, $name, $at) = ($1, $2 // $3, $-[0]); my $args = pos $msk; my $argend = closing($msk, $args);
    my $swift = $pre =~ /\@Test\b/;
    my $runs = $swift || ($name =~ /^test/ && $pre !~ /\b(?:private|fileprivate|static)\b/ && substr($msk, $args, $argend - $args) =~ /^\(\s*\)$/);
    next unless substr($msk, $argend) =~ /^[^{}]*?\{/; my $body = $argend + $+[0] - 1; my $end = closing($msk, $body);
    my $type = ''; for (@types) { $type = $_->[0] if $at >= $_->[1] && $at < $_->[2] }
    my $presrc = substr $src, $at, length $pre; my ($bs, $bm) = (substr($src, $body, $end - $body), substr($msk, $body, $end - $body));
    my %x = (name => $name, type => $type, id => ($type ne '' ? "$type/$name" : $name), file => $file, runs => $runs,
      line => 1 + (substr($src, 0, $at + length $pre) =~ tr/\n//), body => squash($bs), checks => [checks($bs, $bm)],
      skips => count($skip, $pre . $bm), args => $presrc =~ /(arguments\s*:.*)/s ? squash($1) : '');
    unless ($runs) { $t{other}{$name} = \%x; next }
    push @{ $t{tests} }, \%x;
    substr($rest, $at, $end - $at) = blank(substr $rest, $at, $end - $at);
  }
  $t{rest} = $rest; $t{helpers} = [checks($src, $rest)]; $t{skips} = count($skip, $rest); \%t;
}

my @out; sub say_ { push @out, join("\t", @_) }
sub short { my $x = shift; length $x > 90 ? substr($x, 0, 87) . '...' : $x }

my (%old, %new, @oldt, @newt);
for my $f (sort grep { /\.swift$/ && m{(^|/)[^/]*Tests?/|Tests?\.swift$} } keys %status) {
  if ($status{$f} ne 'A') { $old{$f} = read_tests($f, before($f)); push @oldt, @{ $old{$f}{tests} // [] } }
  if ($status{$f} ne 'D') { $new{$f} = read_tests($f, now($f)); push @newt, @{ $new{$f}{tests} // [] } }
}
# Pair each old test with the new one it became: same place, same type, same name, same body.
my (%pair, %taken);
for my $same (sub { $_[0]{file} eq $_[1]{file} && $_[0]{id} eq $_[1]{id} }, sub { $_[0]{id} eq $_[1]{id} },
              sub { $_[0]{name} eq $_[1]{name} && $_[0]{body} eq $_[1]{body} }, sub { $_[0]{body} eq $_[1]{body} && @{ $_[0]{checks} } }, sub { $_[0]{name} eq $_[1]{name} && $_[0]{file} eq $_[1]{file} }) {
  for my $o (grep { !$pair{$_} } @oldt) { for my $n (@newt) { next if $taken{$n} || !$same->($o, $n); $pair{$o} = $n; $taken{$n} = 1; last } }
}
sub missing { my ($a, $b) = @_; my %n; $n{$_}++ for @$b; grep { !$n{$_} || !$n{$_}-- } @$a }   # in a, not in b
for my $o (@oldt) {
  my $n = $pair{$o};
  if (!$n) {
    my $why = 'the test is gone';
    if (my $f = $new{$o->{file}}) {
      my ($x) = grep { $_->{body} eq $o->{body} || $_->{name} eq $o->{name} } values %{ $f->{other} // {} };
      $why = "still there as $x->{name}, but it no longer runs" if $x;
    }
    say_('REMOVED', $o->{id}, "$o->{file}:$o->{line}", $why); next;
  }
  my $at = "$n->{file}:$n->{line}";
  say_('SKIPPED', $n->{id}, $at, 'now skipped, or its failure is expected') if $n->{skips} > $o->{skips};
  my ($was, $is) = (scalar @{ $o->{checks} }, scalar @{ $n->{checks} });
  my @gone = missing($o->{checks}, $n->{checks}); my @added = missing($n->{checks}, $o->{checks});
  if ($is < $was) { say_('FEWER', $n->{id}, $at, "$was checks, now $is; gone: " . short($gone[0] // '')) }
  elsif (@gone) { say_('CHANGED', $n->{id}, $at, 'was ' . short($gone[0]) . (@added ? ', now ' . short($added[0]) : '') . (@gone > 1 ? ' (and ' . (@gone - 1) . ' more)' : '')) }
  say_('CHANGED', $n->{id}, $at, 'was ' . short($o->{args}) . ', now ' . ($n->{args} ne '' ? short($n->{args}) : 'no arguments')) if $o->{args} ne '' && $o->{args} ne $n->{args};
}
# Helpers, setUp and suite settings: whatever is in a test file outside the tests.
# A test renamed so that it no longer runs isn't a helper.
my %oldbody = map { $_->{body} => 1 } @oldt;
for my $n (values %new) { for my $x (values %{ $n->{other} // {} }) { $n->{helpers} = [missing($n->{helpers}, $x->{checks})] if $oldbody{$x->{body}} } }
my @allhelpers = map { @{ $_->{helpers} } } values %new;
for my $f (sort keys %old) {
  my ($o, $n) = ($old{$f}, $new{$f});
  my @gone = missing($o->{helpers}, \@allhelpers);
  my $is = $n ? @{ $n->{helpers} } : 0;
  say_('FEWER', 'shared helpers', $f, scalar(@{ $o->{helpers} }) . " checks, now $is; gone: " . short($gone[0])) if @gone && $is < @{ $o->{helpers} } && $n;
  next unless $n;
  say_('SKIPPED', 'suite or setUp', $f, 'a skip was added outside the tests') if $n->{skips} > $o->{skips};
  for my $k (qw(precision perceptualPrecision accuracy tolerance)) {
    my $re = qr/\b$k\b[^=:\n]*(?::\s*\w+\s*=|[:=])\s*([0-9.]+)/i;
    my @a = $o->{rest} =~ /$re/g; my @b = $n->{rest} =~ /$re/g; next unless @a == @b;
    for (0 .. $#a) { my $up = $k =~ /precision/i; say_('LOOSER', $k, $f, "was $a[$_], now $b[$_]") if $up ? $b[$_] < $a[$_] : $b[$_] > $a[$_] }
  }
}
# Test plans and schemes
sub strings { my $x = shift; ref $x eq 'HASH' ? map { strings($_) } values %$x : ref $x eq 'ARRAY' ? map { strings($_) } @$x : defined $x && !ref $x ? "$x" : () }
sub plan {
  my ($f, $s) = @_; my (%skip, %sel);
  if ($f =~ /\.xctestplan$/) {
    require JSON::PP; my $j = eval { JSON::PP->new->utf8->decode($s) } or return (\%skip, \%sel);
    for my $t (@{ $j->{testTargets} // [] }) {
      my $n = $t->{target}{name} // '?'; $skip{"$n/$_"} = 1 for strings($t->{skippedTests});
      $sel{"$n/$_"} = 1 for strings($t->{selectedTests}); $skip{"$n (whole target)"} = 1 if exists $t->{enabled} && !$t->{enabled};
      $sel{"$n (every test)"} = 1 unless $t->{selectedTests};
    }
  } else {
    while ($s =~ m{<TestableReference(.*?)</TestableReference>}gs) {
      my $r = $1; my ($n) = $r =~ /BlueprintName\s*=\s*"([^"]+)"/; $n //= '?';
      $skip{"$n (whole target)"} = 1 if $r =~ /^[^>]*skipped\s*=\s*"YES"/;
      if ($r =~ m{<SkippedTests>(.*?)</SkippedTests>}s) { my $x = $1; $skip{"$n/$1"} = 1 while $x =~ /Identifier\s*=\s*"([^"]+)"/g }
    }
  }
  (\%skip, \%sel);
}
for my $f (sort grep { /\.(xctestplan|xcscheme)$/ && $status{$_} eq 'M' } keys %status) {
  my ($os, $ol) = plan($f, before($f)); my ($ns, $nl) = plan($f, now($f));
  say_('SKIPPED', $_, $f, 'now skipped here') for sort grep { !$os->{$_} } keys %$ns;
  my %seen = map { m{^([^/(]+?)(?:/| \()} ? ($1 => 1) : () } keys %$nl;
  for (sort grep { !$nl->{$_} } keys %$ol) { my ($t) = m{^([^/(]+?)(?:/| \()}; next if $nl->{"$t (every test)"}; say_('SKIPPED', $_, $f, $seen{$t} ? 'no longer selected here' : 'its target is no longer in this plan') }
}
for my $f (sort keys %status) {
  next if $status{$f} eq 'A';
  say_('SNAPSHOT', $f =~ m{([^/]+)$}, $f, $status{$f} eq 'D' ? 'reference image deleted' : 're-recorded') if $f =~ m{(^|/)(__Snapshots__|ReferenceImages[^/]*)/};
  if ($f =~ m{(^|/)\.coverage-baseline$}) {
    my ($a) = before($f) =~ /([0-9.]+)/; my ($b) = now($f) =~ /([0-9.]+)/;
    say_('BASELINE', 'coverage', $f, defined $b ? "was $a, now $b" : 'removed') if defined $a && (!defined $b || $b < $a);
  }
}
for my $f (sort grep { m{(^|/)\.swiftlint-baseline\.json$} && $status{$_} eq 'M' } keys %status) {
  my ($a, $b) = map { count(qr/"ruleIdentifier"/, $_) } before($f), now($f);
  say_('BASELINE', 'lint', $f, "was $a ignored violations, now $b") if $b > $a;
}
print "$_\n" for @out;
printf "%d existing tests in changed files compared: %s.\n", scalar @oldt, @out ? scalar(@out) . ' to explain' : 'none weakened';
exit(@out ? 1 : 0);
PERL
